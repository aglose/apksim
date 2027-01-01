package dev.apksim.art;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.Shape;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Rectangle2D;
import java.util.ArrayList;
import java.util.List;

/** LayerDrawable and the kinds built on it: transitions, ripples and adaptive icons. */
class LayerDrawables extends Drawables {
  static final int MASK = 0x0102002e; // android.R.id.mask
  private static final int UNSET = Integer.MIN_VALUE;

  static final class Layer {
    Obj d;
    int id = -1, gravity, w = -1, h = -1, l, t, r, b, start = UNSET, end = UNSET;
    int[] pad;
    Layer(Obj d) { this.d = d; }
  }

  final List<Layer> layers = new ArrayList<>();
  private boolean stack;
  private final int[] own = {-1, -1, -1, -1};
  private int ownStart = -1, ownEnd = -1;
  private int opaque;

  final Layer add(Obj d) {
    Layer layer = new Layer(d);
    layers.add(layer);
    attach(d);
    return layer;
  }
  private void attach(Obj d) {
    if (d == null) return;
    vm.call(d, "setCallback", "(" + CALLBACK + ")V", peer);
    if (states.length > 0) state(vm, d, states);
    if (level != 0) level(vm, d, level);
    if (direction != 0) vm.call(d, "setLayoutDirection", "(I)Z", direction);
  }
  private void replace(int index, Obj d) {
    Layer layer = layers.get(index);
    if (layer.d != null) vm.call(layer.d, "setCallback", "(" + CALLBACK + ")V", (Object) null);
    layer.d = d;
    attach(d);
    onBounds();
    invalidate();
  }

  private int left(Layer c) { int v = direction == 1 ? c.end : c.start; return v == UNSET ? c.l : v; }
  private int right(Layer c) { int v = direction == 1 ? c.start : c.end; return v == UNSET ? c.r : v; }

  /** The size of the drawable around its layers, whose paddings add up when they nest. */
  private int size(boolean across) {
    int size = -1, before = 0, after = 0;
    for (Layer c : layers) {
      if (c.d == null) continue;
      int own = across ? c.w >= 0 ? c.w : width(vm, c.d) : c.h >= 0 ? c.h : height(vm, c.d);
      if (own >= 0) size = Math.max(size, own + (across ? left(c) + right(c) : c.t + c.b) + before + after);
      if (!stack) {
        int[] p = padding(vm, c.d);
        if (p != null) { before += p[across ? 0 : 1]; after += p[across ? 2 : 3]; }
      }
    }
    return size;
  }
  @Override int width() { return size(true); }
  @Override int height() { return size(false); }

  @Override int[] padding() {
    int[] out = new int[4];
    for (Layer c : layers) {
      int[] p = c.d == null ? null : padding(vm, c.d);
      if (p == null) continue;
      for (int i = 0; i < 4; i++) out[i] = stack ? Math.max(out[i], p[i]) : out[i] + p[i];
    }
    for (int i = 0; i < 4; i++) if (own[i] >= 0) out[i] = own[i];
    boolean rtl = direction == 1;
    if (ownStart >= 0) out[rtl ? 2 : 0] = ownStart;
    if (ownEnd >= 0) out[rtl ? 0 : 2] = ownEnd;
    return out;
  }

  @Override void onBounds() {
    int pl = 0, pt = 0, pr = 0, pb = 0;
    for (Layer c : layers) {
      if (c.d == null) continue;
      Rectangle in = new Rectangle(left + left(c) + pl, top + c.t + pt, 0, 0);
      in.width = right - right(c) - pr - in.x;
      in.height = bottom - c.b - pb - in.y;
      int w = c.w, h = c.h, gravity = c.gravity;
      // A layer without a gravity fills each side it has no size for.
      if ((gravity & 7) == 0) gravity |= w < 0 ? 7 : 0x800003;
      if ((gravity & 0x70) == 0) gravity |= h < 0 ? 0x70 : 0x30;
      if (w < 0) w = width(vm, c.d);
      if (h < 0) h = height(vm, c.d);
      if (w < 0) gravity |= 7;
      if (h < 0) gravity |= 0x70;
      bounds(vm, c.d, place(gravity, w, h, in, direction));
      if (!stack) {
        int[] p = padding(vm, c.d);
        if (p != null) { pl += p[0]; pt += p[1]; pr += p[2]; pb += p[3]; }
      }
    }
  }

  @Override void nextFrame() {
    for (Layer layer : layers) if (!(this instanceof Ripple && layer.id == MASK)) nextFrame(layer.d);
  }
  @Override void draw(GuestCanvas c) { for (Layer layer : layers) if (layer.d != null) draw(vm, layer.d, c); }

  @Override boolean stateful() {
    for (Layer c : layers) if (c.d != null && stateful(vm, c.d)) return true;
    return super.stateful();
  }
  @Override boolean onState(int[] now) {
    boolean changed = false;
    for (Layer c : layers) if (c.d != null) changed |= state(vm, c.d, now);
    if (changed) onBounds();
    return changed;
  }
  @Override boolean onLevel(int now) {
    boolean changed = false;
    for (Layer c : layers) if (c.d != null) changed |= level(vm, c.d, now);
    if (changed) onBounds();
    return changed;
  }
  @Override boolean onDirection(int now) {
    boolean changed = false;
    for (Layer c : layers) if (c.d != null) changed |= (int) vm.call(c.d, "setLayoutDirection", "(I)Z", now) != 0;
    onBounds();
    return changed;
  }
  @Override void onVisible(boolean restart) {
    for (Layer c : layers) if (c.d != null) vm.call(c.d, "setVisible", "(ZZ)Z", visible ? 1 : 0, restart ? 1 : 0);
  }
  @Override void setAlpha(int a) { alpha = a; each("setAlpha", "(I)V", a); }
  @Override void setFilter(Obj f) { filter = f; each("setColorFilter", "(Landroid/graphics/ColorFilter;)V", f); }
  @Override void setTint(Obj list) { tint = list; each("setTintList", "(" + Colors.LIST + ")V", list); }
  @Override void setTintMode(Blend mode) {
    tintMode = mode;
    each("setTintBlendMode", "(Landroid/graphics/BlendMode;)V", vm.framework.graphics.constant("Landroid/graphics/BlendMode;", mode.name()));
  }
  final void each(String name, String signature, Object... a) { for (Layer c : layers) if (c.d != null) vm.call(c.d, name, signature, a); }
  @Override void hotspot(float x, float y) { each("setHotspot", "(FF)V", Gfx.bits(x), Gfx.bits(y)); }
  @Override void hotspot(int l, int t, int r, int b) { each("setHotspotBounds", "(IIII)V", l, t, r, b); }
  @Override void jump() { each("jumpToCurrentState", "()V"); }
  @Override int opacity() {
    if (opaque != 0) return opaque;
    int out = -2;
    boolean first = true;
    for (Layer c : layers) if (c.d != null) {
      int o = (int) vm.call(c.d, "getOpacity", "()I");
      out = first ? o : DrawableXml.opacity(out, o);
      first = false;
    }
    return out;
  }
  @Override void outline(Obj out) {
    for (Layer c : layers) if (c.d != null) {
      vm.call(c.d, "getOutline", "(" + Paths.OUTLINE + ")V", out);
      if (out.data != null) return;
    }
  }

  @Override boolean shares() {
    for (Layer c : layers) if (!shares(vm, c.d)) return false;
    return true;
  }
  LayerDrawables fresh() { return new LayerDrawables(); }
  @Override Drawables copy() {
    LayerDrawables out = fresh();
    out.like(this);
    out.peer = new Obj(peer.type);
    out.peer.data = out;
    out.stack = stack;
    out.opaque = opaque;
    System.arraycopy(own, 0, out.own, 0, 4);
    out.ownStart = ownStart;
    out.ownEnd = ownEnd;
    for (Layer c : layers) {
      Layer n = out.add(another(vm, c.d));
      n.id = c.id;
      n.gravity = c.gravity;
      n.w = c.w;
      n.h = c.h;
      n.l = c.l;
      n.t = c.t;
      n.r = c.r;
      n.b = c.b;
      n.start = c.start;
      n.end = c.end;
    }
    return out;
  }

  @Override void inflate(DrawableXml xml) {
    stack = xml.whole("paddingMode", 0) == 1;
    opaque = xml.whole("opacity", 0);
    for (int i = 0; i < 4; i++) own[i] = xml.size(new String[]{"paddingLeft", "paddingTop", "paddingRight", "paddingBottom"}[i], -1);
    ownStart = xml.size("paddingStart", -1);
    ownEnd = xml.size("paddingEnd", -1);
    for (DrawableXml item : xml.children()) {
      if (!item.name().equals("item")) continue;
      Obj d = item.content();
      if (d == null) throw new Vm.Thrown(new RuntimeException("<item> tag requires a 'drawable' attribute or child tag defining a drawable"));
      Layer c = add(d);
      c.id = item.identity();
      c.gravity = item.whole("gravity", 0);
      c.w = item.size("width", -1);
      c.h = item.size("height", -1);
      c.l = item.offset("left", 0);
      c.t = item.offset("top", 0);
      c.r = item.offset("right", 0);
      c.b = item.offset("bottom", 0);
      c.start = item.offset("start", UNSET);
      c.end = item.offset("end", UNSET);
    }
    xml.common(this);
  }

  final int index(int id) {
    for (int i = layers.size() - 1; i >= 0; i--) if (layers.get(i).id == id) return i;
    return -1;
  }

  @Override Object call(String name, String method, Object[] a) {
    switch (name) {
      case "<init>" -> { for (Object d : (Object[]) a[0]) add((Obj) d); }
      case "getNumberOfLayers" -> { return layers.size(); }
      case "getDrawable" -> { return layers.get((int) a[0]).d; }
      case "setDrawable" -> replace((int) a[0], (Obj) a[1]);
      case "getId" -> { return layers.get((int) a[0]).id; }
      case "setId" -> layers.get((int) a[0]).id = (int) a[1];
      case "findDrawableByLayerId" -> { int i = index((int) a[0]); return i < 0 ? null : layers.get(i).d; }
      case "findIndexByLayerId" -> { return index((int) a[0]); }
      case "setDrawableByLayerId" -> {
        int i = index((int) a[0]);
        if (i < 0) return 0;
        replace(i, (Obj) a[1]);
        return 1;
      }
      case "addLayer" -> {
        add((Obj) a[0]);
        onBounds();
        return layers.size() - 1;
      }
      case "getLayerWidth" -> { return layers.get((int) a[0]).w; }
      case "getLayerHeight" -> { return layers.get((int) a[0]).h; }
      case "getLayerGravity" -> { return layers.get((int) a[0]).gravity; }
      case "getLayerInsetLeft" -> { return layers.get((int) a[0]).l; }
      case "getLayerInsetTop" -> { return layers.get((int) a[0]).t; }
      case "getLayerInsetRight" -> { return layers.get((int) a[0]).r; }
      case "getLayerInsetBottom" -> { return layers.get((int) a[0]).b; }
      case "getLayerInsetStart" -> { return layers.get((int) a[0]).start; }
      case "getLayerInsetEnd" -> { return layers.get((int) a[0]).end; }
      case "getPaddingMode" -> { return stack ? 1 : 0; }
      case "getLeftPadding" -> { return own[0]; }
      case "getTopPadding" -> { return own[1]; }
      case "getRightPadding" -> { return own[2]; }
      case "getBottomPadding" -> { return own[3]; }
      case "getStartPadding" -> { return ownStart; }
      case "getEndPadding" -> { return ownEnd; }
      default -> {
        if (!name.startsWith("setLayer") && !name.startsWith("setPadding") && !name.equals("setOpacity") || name.equals("setLayoutDirection"))
          return Platform.MISSING;
        Layer c = name.startsWith("setLayer") ? layers.get((int) a[0]) : null;
        switch (name) {
          case "setLayerWidth" -> c.w = (int) a[1];
          case "setLayerHeight" -> c.h = (int) a[1];
          case "setLayerSize" -> { c.w = (int) a[1]; c.h = (int) a[2]; }
          case "setLayerGravity" -> c.gravity = (int) a[1];
          case "setLayerInset" -> { c.l = (int) a[1]; c.t = (int) a[2]; c.r = (int) a[3]; c.b = (int) a[4]; c.start = c.end = UNSET; }
          case "setLayerInsetRelative" -> { c.start = (int) a[1]; c.t = (int) a[2]; c.end = (int) a[3]; c.b = (int) a[4]; }
          case "setLayerInsetLeft" -> c.l = (int) a[1];
          case "setLayerInsetTop" -> c.t = (int) a[1];
          case "setLayerInsetRight" -> c.r = (int) a[1];
          case "setLayerInsetBottom" -> c.b = (int) a[1];
          case "setLayerInsetStart" -> c.start = (int) a[1];
          case "setLayerInsetEnd" -> c.end = (int) a[1];
          case "setPaddingMode" -> stack = (int) a[0] == 1;
          case "setPadding" -> { for (int i = 0; i < 4; i++) own[i] = (int) a[i]; ownStart = ownEnd = -1; }
          case "setPaddingRelative" -> { ownStart = (int) a[0]; own[1] = (int) a[1]; ownEnd = (int) a[2]; own[3] = (int) a[3]; own[0] = own[2] = -1; }
          case "setOpacity" -> opaque = (int) a[0];
          default -> { return Platform.MISSING; }
        }
        onBounds();
        invalidate();
      }
    }
    return null;
  }

  // ---- TransitionDrawable ----

  static final class Transition extends LayerDrawables {
    private boolean cross, backwards, moving;
    private int length, from, to, now;
    private long started;

    private void advance() {
      if (moving) {
        double t = length == 0 ? 1 : Math.min(1., (vm.framework.now() - started) / (double) length);
        now = (int) (from + (to - from) * t);
        if (t >= 1) moving = false;
        else animate();
      }
    }
    @Override void nextFrame() {
      advance();
      if (layers.size() < 2) { super.nextFrame(); return; }
      if (!cross || now < 255) nextFrame(layers.get(0).d);
      if (now > 0) nextFrame(layers.get(1).d);
    }
    @Override void draw(GuestCanvas c) {
      advance();
      if (layers.size() < 2) { super.draw(c); return; }
      Obj below = layers.get(0).d, above = layers.get(1).d;
      if (!cross || now < 255) {
        if (cross) vm.call(below, "setAlpha", "(I)V", 255 - now);
        draw(vm, below, c);
        if (cross) vm.call(below, "setAlpha", "(I)V", 255);
      }
      if (now > 0) {
        vm.call(above, "setAlpha", "(I)V", now);
        draw(vm, above, c);
        vm.call(above, "setAlpha", "(I)V", 255);
      }
    }
    private void go(int from, int to, int length) {
      this.from = from;
      this.to = to;
      this.length = length;
      started = vm.framework.now();
      moving = true;
      invalidate();
    }
    @Override LayerDrawables fresh() {
      Transition t = new Transition();
      t.cross = cross;
      return t;
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "startTransition" -> { backwards = false; go(0, 255, (int) a[0]); }
        case "reverseTransition" -> {
          backwards = !backwards && (now > 0 || moving);
          go(moving ? now : backwards ? 255 : 0, backwards ? 0 : 255, (int) a[0]);
        }
        case "resetTransition" -> { now = 0; moving = false; backwards = false; invalidate(); }
        case "setCrossFadeEnabled" -> cross = (int) a[0] != 0;
        case "isCrossFadeEnabled" -> { return cross ? 1 : 0; }
        default -> { return super.call(name, method, a); }
      }
      return null;
    }
  }

  // ---- RippleDrawable ----

  static final class Ripple extends LayerDrawables {
    private static final int ENTER = 225, EXIT = 150;
    private Obj color;
    private int radius = -1;
    private boolean pressed, focused, hovered;
    private float x = Float.NaN, y;
    private long began = -1, ended = -1;

    @Override boolean stateful() { return true; }
    @Override boolean onState(int[] now) {
      super.onState(now);
      boolean on = false, press = false, focus = false, hover = false;
      for (int s : now) {
        on |= s == ENABLED;
        press |= s == PRESSED;
        focus |= s == FOCUSED;
        hover |= s == HOVERED;
      }
      press &= on;
      if (press && !pressed) { began = vm.framework.now(); ended = -1; }
      else if (!press && pressed) ended = vm.framework.now();
      boolean changed = press != pressed || focus != focused || hover != hovered;
      pressed = press;
      focused = focus;
      hovered = hover;
      if (changed) invalidate();
      return changed;
    }
    @Override void hotspot(float x, float y) { this.x = x; this.y = y; }
    @Override void jump() {
      super.jump();
      if (!pressed) began = ended = -1;
      else began = Math.min(began, vm.framework.now() - ENTER);
      invalidate();
    }

    private Obj mask() { int i = index(MASK); return i < 0 ? null : layers.get(i).d; }
    private Rectangle2D reach() {
      double r = radius >= 0 ? radius : Math.hypot(right - left, bottom - top) / 2;
      return new Rectangle2D.Double((left + right) / 2. - r, (top + bottom) / 2. - r, 2 * r, 2 * r);
    }

    @Override void nextFrame() {
      super.nextFrame();
      if (began >= 0 && vm.framework.now() < (pressed ? began + ENTER : Math.max(ended, began + ENTER) + EXIT)) animate();
    }
    @Override void draw(GuestCanvas c) {
      for (Layer layer : layers) if (layer.d != null && layer.id != MASK) draw(vm, layer.d, c);
      long now = vm.framework.now();
      double grow = began < 0 ? 0 : Math.min(1, (now - began) / (double) ENTER), fade = pressed ? 1 : 0;
      if (began >= 0 && !pressed) {
        // A quick tap still shows the whole wave before it fades.
        long from = Math.max(ended, began + ENTER);
        fade = now < from ? 1 : Math.max(0, 1 - (now - from) / (double) EXIT);
        if (fade == 0) began = -1;
      }
      int argb = color == null ? 0 : Colors.at(color, states);
      double back = focused ? .6 : hovered ? .2 : 0;
      if (began >= 0 && (grow < 1 || !pressed)) animate();
      if (fade <= 0 && back <= 0 || argb >>> 24 == 0) return;
      boolean bounded = !layers.isEmpty();
      // Ripple and background each use half of the color's strength at most.
      int a = Math.min(128, argb >>> 24) * alpha / 255;
      c.save();
      if (bounded) c.clip(rect(), "INTERSECT");
      Obj mask = mask();
      boolean masked = bounded && !solid(mask);
      if (masked) c.saveLayer(rect(), null, null);
      Rectangle2D whole = reach();
      if (back > 0) c.draw(new Ellipse2D.Double(whole.getX(), whole.getY(), whole.getWidth(), whole.getHeight()),
          tinted(argb, (int) (a * back)));
      if (fade > 0) {
        double t = 1 - Math.pow(1 - grow, 3), full = whole.getWidth() / 2, r = full * (.3 + .7 * t);
        double cx = whole.getCenterX(), cy = whole.getCenterY();
        if (!Float.isNaN(x) && bounded) { cx = x + (cx - x) * t; cy = y + (cy - y) * t; }
        c.draw(new Ellipse2D.Double(cx - r, cy - r, 2 * r, 2 * r), tinted(argb, (int) (a * fade)));
      }
      if (masked) {
        Ink in = new Ink(0xff000000);
        in.xfer = GuestCanvas.xfer(Blend.DST_IN);
        c.saveLayer(rect(), in, null);
        if (mask != null) draw(vm, mask, c);
        else for (Layer layer : layers) if (layer.d != null) draw(vm, layer.d, c);
        c.restore();
        c.restore();
      }
      c.restore();
    }
    private Ink tinted(int argb, int a) {
      Ink ink = new Ink(a << 24 | argb & 0xffffff);
      ink.colorFilter = tone();
      return ink;
    }
    /** Whether clipping to the bounds already gives the mask's shape. */
    private boolean solid(Obj mask) {
      if (mask != null) return (int) vm.call(mask, "getOpacity", "()I") == -1;
      for (Layer layer : layers) if (layer.d != null && (int) vm.call(layer.d, "getOpacity", "()I") == -1) return true;
      return false;
    }

    @Override int[] padding() { return layers.isEmpty() ? null : super.padding(); }
    @Override void outline(Obj out) {
      for (Layer layer : layers) if (layer.id != MASK && layer.d != null) {
        vm.call(layer.d, "getOutline", "(" + Paths.OUTLINE + ")V", out);
        if (out.data != null) return;
      }
    }
    @Override LayerDrawables fresh() {
      Ripple r = new Ripple();
      r.color = color;
      r.radius = radius;
      return r;
    }
    @Override void inflate(DrawableXml xml) {
      color = xml.colors("color");
      if (color == null) throw new Vm.Thrown(new IllegalStateException("<ripple> requires a valid color attribute"));
      radius = xml.size("radius", -1);
      super.inflate(xml);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>" -> {
          color = (Obj) a[0];
          if (color == null) throw new Vm.Thrown(new IllegalArgumentException("RippleDrawable requires a non-null color"));
          if (a[1] != null) add((Obj) a[1]);
          if (a[2] != null) add((Obj) a[2]).id = MASK;
        }
        case "setColor" -> { color = (Obj) a[0]; invalidate(); }
        case "getEffectColor" -> { return color; }
        case "setEffectColor" -> color = (Obj) a[0]; // the sparkles' color, which this solid ripple shares
        case "setRadius" -> { radius = (int) a[0]; invalidate(); }
        case "getRadius" -> { return radius; }
        case "setDrawableByLayerId" -> {
          if ((int) a[0] == MASK && index(MASK) < 0) {
            if (a[1] != null) { add((Obj) a[1]).id = MASK; onBounds(); }
            return 1;
          }
          return super.call(name, method, a);
        }
        default -> { return super.call(name, method, a); }
      }
      return null;
    }
  }

  // ---- AdaptiveIconDrawable ----

  static final class Adaptive extends LayerDrawables {
    private Obj monochrome;
    // Layers extend a quarter beyond the visible icon on every side for launcher effects.
    @Override void onBounds() {
      int w = right - left, h = bottom - top, x = w / 4, y = h / 4;
      for (Layer c : layers) if (c.d != null) bounds(vm, c.d, left - x, top - y, right + x, bottom + y);
      if (monochrome != null) bounds(vm, monochrome, left - x, top - y, right + x, bottom + y);
    }
    private int inner(int size) { return size < 0 ? -1 : (int) (size / 1.5f); }
    @Override int width() { return inner(super.width()); }
    @Override int height() { return inner(super.height()); }
    @Override int[] padding() { return null; }
    /** Android's own icon shape, a square with softened corners. Makers replace it with circles and others. */
    private Shape mask() { return Paths.rounded(rect(), (right - left) * .08, (bottom - top) * .08); }
    @Override void draw(GuestCanvas c) {
      c.save();
      c.clip(mask(), "INTERSECT");
      Ink black = new Ink(0xff000000);
      c.draw(rect(), black); // a missing or transparent background shows black
      for (Layer layer : layers) if (layer.d != null) draw(vm, layer.d, c);
      c.restore();
    }
    @Override int opacity() { return -3; }
    @Override void outline(Obj out) { out.data = new Paths.Trace(mask()); }
    @Override LayerDrawables fresh() {
      Adaptive a = new Adaptive();
      a.monochrome = another(vm, monochrome);
      return a;
    }
    @Override void inflate(DrawableXml xml) {
      Obj back = null, front = null;
      for (DrawableXml part : xml.children()) switch (part.name()) {
        case "background" -> back = part.content();
        case "foreground" -> front = part.content();
        case "monochrome" -> monochrome = part.content();
        default -> throw new UnsupportedOperationException("<adaptive-icon> with <" + part.name() + ">");
      }
      add(back);
      add(front);
    }
    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "<init>" -> {
          add((Obj) a[0]);
          add((Obj) a[1]);
          if (a.length > 2) monochrome = (Obj) a[2];
        }
        case "getBackground" -> { return layers.get(0).d; }
        case "getForeground" -> { return layers.get(1).d; }
        case "getMonochrome" -> { return monochrome; }
        case "getIconMask" -> {
          Obj path = vm.allocate(Paths.PATH);
          path.data = new Paths.Trace(mask());
          return path;
        }
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }
}
