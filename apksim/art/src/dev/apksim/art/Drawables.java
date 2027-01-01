package dev.apksim.art;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.Graphics2D;
import java.awt.Rectangle;
import java.util.Arrays;

/**
 * State and behavior every android.graphics.drawable.Drawable has. Subclasses draw one kind each. The guest object's
 * data is one of these, also for a class of the app that extends a platform drawable, whose overrides win because
 * everything here reaches other drawables, and its own hooks, through the machine.
 */
class Drawables {
  static final String PACKAGE = "Landroid/graphics/drawable/";
  static final String BASE = PACKAGE + "Drawable;", BITMAP = PACKAGE + "BitmapDrawable;", STATE = PACKAGE + "Drawable$ConstantState;";
  static final String CALLBACK = PACKAGE + "Drawable$Callback;", RECT = Geometry.RECT;
  static final int PRESSED = 0x010100a7, FOCUSED = 0x0101009c, HOVERED = 0x01010367, ENABLED = 0x0101009e;

  Vm vm;
  Obj peer;
  int left, top, right, bottom, level, direction, changing;
  int[] states = {};
  boolean visible = true;
  int alpha = 255;
  Obj filter, tint;
  Blend tintMode = Blend.SRC_IN;
  private Obj bounds, callback, tinted;
  private int tintedColor;
  private boolean asked;

  // ---- what a kind of drawable answers ----

  void draw(GuestCanvas c) { throw new Vm.Thrown(new AbstractMethodError("draw on " + peer.type)); }
  int width() { return -1; }
  int height() { return -1; }
  /** Left, top, right, bottom, or null for none. */
  int[] padding() { return null; }
  boolean stateful() { return tint != null && Colors.stateful(tint); }
  /** True when the new state changes what is drawn. */
  boolean onState(int[] now) { return tint != null && Colors.stateful(tint); }
  boolean onLevel(int now) { return false; }
  boolean onDirection(int now) { return false; }
  void onBounds() {}
  void onVisible(boolean restart) {}
  int opacity() { return -3; }
  void outline(Obj out) {
    if (right > left && bottom > top) vm.call(out, "setRect", "(IIII)V", left, top, right, bottom);
    Beans.set(out, "alpha", 0);
  }
  void setAlpha(int a) { alpha = a; }
  void setFilter(Obj f) { filter = f; }
  void setTint(Obj list) { tint = list; }
  void setTintMode(Blend mode) { tintMode = mode; }
  void hotspot(float x, float y) {}
  void hotspot(int l, int t, int r, int b) {}
  void jump() {}
  boolean mirrored() { return false; }
  /** A fresh drawable from the same constant state, or null for a kind that has none. */
  Drawables copy() { return null; }
  /** Whether others can be made from this one's state: not when it holds a drawable of the app's that has none. */
  boolean shares() { return true; }
  static boolean shares(Vm vm, Obj d) { return d == null || vm.call(d, "getConstantState", "()" + STATE) != null; }
  /** Fill in from XML. */
  void inflate(DrawableXml xml) { throw new UnsupportedOperationException("inflate " + peer.type); }
  Object call(String name, String method, Object[] a) { return Platform.MISSING; }

  // ---- helpers for the kinds ----

  final Drawables like(Drawables from) {
    vm = from.vm;
    alpha = from.alpha;
    filter = from.filter;
    tint = from.tint;
    tintMode = from.tintMode;
    changing = from.changing;
    return this;
  }

  final Rectangle rect() { return new Rectangle(left, top, right - left, bottom - top); }

  /** The color filter in effect: an explicit one wins over the tint. */
  final Obj tone() {
    if (filter != null) return filter;
    if (tint == null || tintMode == null) return null;
    int color = Colors.at(tint, states);
    if (tinted == null || color != tintedColor) {
      tinted = Blend.tint(vm, color, tintMode);
      tintedColor = color;
    }
    return tinted;
  }

  final int faded(int argb) { return alpha == 255 ? argb : (argb >>> 24) * (alpha + (alpha >> 7)) >> 8 << 24 | argb & 0xffffff; }

  /** A paint with this drawable's alpha and filter. */
  final Ink ink(int argb) {
    Ink ink = new Ink(faded(argb));
    ink.colorFilter = tone();
    return ink;
  }

  final void invalidate() { vm.call(peer, "invalidateSelf", "()V"); }
  /** Ask for another frame while an animation runs. */
  final void animate() { animate(16); }
  final void animate(long delay) {
    if (asked) return;
    asked = true;
    vm.framework.graphics.later(delay, () -> {
      asked = false;
      invalidate();
    });
  }

  // A headless traversal skips paint. Keep the timers that draw() would arm
  // for the displayed children, without calling guest draw methods.
  static void nextFrame(Obj d) {
    if (d != null && d.data instanceof Drawables host && host.visible) host.nextFrame();
  }
  void nextFrame() {}

  private void paint(GuestCanvas c) {
    draw(c);
    // A custom view can draw an animated drawable without registering a callback.
    // Its next frame then invalidates the window alone.
    if (asked) c.liveContent();
  }

  // ---- calls on any drawable, the app's own classes included ----

  private static Drawables plain(Obj d) { return d.type.startsWith(PACKAGE) ? (Drawables) d.data : null; }

  static void draw(Vm vm, Obj d, GuestCanvas c) {
    Drawables host = plain(d);
    if (host != null) host.paint(c);
    else vm.call(d, "draw", GuestCanvas.DRAW, c.peer);
  }
  static int width(Vm vm, Obj d) { Drawables h = plain(d); return h != null ? h.width() : (int) vm.call(d, "getIntrinsicWidth", "()I"); }
  static int height(Vm vm, Obj d) { Drawables h = plain(d); return h != null ? h.height() : (int) vm.call(d, "getIntrinsicHeight", "()I"); }
  static void bounds(Vm vm, Obj d, int l, int t, int r, int b) { vm.call(d, "setBounds", "(IIII)V", l, t, r, b); }
  static void bounds(Vm vm, Obj d, Rectangle r) { bounds(vm, d, r.x, r.y, r.x + r.width, r.y + r.height); }
  static boolean state(Vm vm, Obj d, int[] states) { return (int) vm.call(d, "setState", "([I)Z", (Object) states) != 0; }
  static boolean level(Vm vm, Obj d, int level) { return (int) vm.call(d, "setLevel", "(I)Z", level) != 0; }
  static boolean stateful(Vm vm, Obj d) { Drawables h = plain(d); return h != null ? h.stateful() : (int) vm.call(d, "isStateful", "()Z") != 0; }
  static int[] padding(Vm vm, Obj d) {
    Drawables h = plain(d);
    if (h != null) return h.padding();
    Obj r = vm.construct(RECT);
    return (int) vm.call(d, "getPadding", "(" + RECT + ")Z", r) == 0 ? null
        : new int[]{Geometry.get(r, "left"), Geometry.get(r, "top"), Geometry.get(r, "right"), Geometry.get(r, "bottom")};
  }
  /** Another instance for a copied container, or the same one when the app's class has no constant state. */
  static Obj another(Vm vm, Obj d) {
    if (d == null) return null;
    Obj state = (Obj) vm.call(d, "getConstantState", "()" + STATE);
    return state == null ? d : (Obj) vm.call(state, "newDrawable", "()" + BASE);
  }

  /** Draw at a position of a host Graphics2D, as a View draws its background. */
  static void render(Vm vm, Obj d, Graphics2D source, int left, int top, int w, int h, View focus) {
    if (d == null || w <= 0 || h <= 0) return;
    bounds(vm, d, 0, 0, w, h);
    Graphics2D g = (Graphics2D) source.create();
    g.translate(left, top);
    try (GuestCanvas canvas = new GuestCanvas(g, w, h, focus)) { draw(vm, d, canvas); }
  }

  /** The view's own state, before the view draws its background, picture or foreground. */
  static void follow(Vm vm, Obj d, View v) {
    if (stateful(vm, d)) state(vm, d, (int[]) vm.call(v.peer, "getDrawableState", "()[I"));
  }

  // ---- making drawables ----

  static Obj wrap(Vm vm, String type, Drawables d) {
    Obj peer = vm.allocate(type.endsWith(";") ? type : PACKAGE + type + ";");
    d.vm = vm;
    d.peer = peer;
    peer.data = d;
    return peer;
  }

  static Obj load(Vm vm, int id) { return load(vm, id, null); }
  static Obj load(Vm vm, int id, Obj theme) { return DrawableXml.load(vm, id, theme, 0); }
  static Obj vector(Vm vm, int id, Layouts.Tag tag) {
    Obj peer = wrap(vm, "VectorDrawable", new VectorDrawables());
    ((Drawables) peer.data).inflate(new DrawableXml(vm, null, tag, id, 0));
    return peer;
  }
  static Obj vmColor(Vm vm, int argb) { return wrap(vm, "ColorDrawable", new ImageDrawables.Plain(argb)); }
  static Obj bitmap(Vm vm, Obj image) { return wrap(vm, "BitmapDrawable", new ImageDrawables.Bitmap(image)); }
  static Obj movie(Vm vm, Images.Movie movie, int w, int h) { return wrap(vm, "AnimatedImageDrawable", new ImageDrawables.Movie(movie, w, h)); }

  static Obj filter(Vm vm, Object[] args) {
    return Blend.tint(vm, (int) args[0], args.length == 1 ? Blend.SRC_IN : Blend.of(args[1]));
  }

  /** The host side of a platform type. */
  private static Drawables create(String owner) {
    String name = owner.substring(PACKAGE.length(), owner.length() - 1);
    return switch (name) {
      case "Drawable" -> new Drawables();
      case "ColorDrawable" -> new ImageDrawables.Plain(0);
      case "ColorStateListDrawable" -> new ImageDrawables.States();
      case "BitmapDrawable" -> new ImageDrawables.Bitmap(null);
      case "NinePatchDrawable" -> new ImageDrawables.Nine();
      case "ShapeDrawable", "PaintDrawable" -> new ImageDrawables.Shaped();
      case "PictureDrawable" -> new ImageDrawables.Pictured();
      case "AnimatedImageDrawable" -> new ImageDrawables.Movie(null, 0, 0);
      case "GradientDrawable" -> new GradientDrawables();
      case "LayerDrawable" -> new LayerDrawables();
      case "TransitionDrawable" -> new LayerDrawables.Transition();
      case "RippleDrawable" -> new LayerDrawables.Ripple();
      case "AdaptiveIconDrawable" -> new LayerDrawables.Adaptive();
      case "DrawableWrapper" -> new WrapperDrawables();
      case "InsetDrawable" -> new WrapperDrawables.Inset();
      case "ClipDrawable" -> new WrapperDrawables.Clip();
      case "ScaleDrawable" -> new WrapperDrawables.Scale();
      case "RotateDrawable" -> new WrapperDrawables.Rotate();
      case "StateListDrawable" -> new ContainerDrawables.States();
      case "LevelListDrawable" -> new ContainerDrawables.Levels();
      case "AnimationDrawable" -> new ContainerDrawables.Frames();
      case "AnimatedStateListDrawable" -> new ContainerDrawables.Animated();
      case "VectorDrawable" -> new VectorDrawables();
      case "AnimatedVectorDrawable" -> new VectorDrawables.Animated();
      default -> throw new UnsupportedOperationException("drawable " + owner);
    };
  }

  static Object invoke(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    if (owner.equals(STATE)) return state(vm, self, name, method, a);
    if (self == null) return DrawableXml.statics(vm, owner, name, method, a);
    if (name.equals("<init>")) {
      Drawables d = create(owner);
      d.vm = vm;
      d.peer = self;
      self.data = d;
      if (a.length > 0 && d.call(name, method, a) == Platform.MISSING) throw new UnsupportedOperationException(owner + "." + method);
      return null;
    }
    Drawables d = (Drawables) self.data;
    // The app may call setters from its superclass constructor chain, before this class has any state.
    if (d == null) throw new UnsupportedOperationException(owner + "." + method + " before its constructor");
    Object own = d.call(name, method, a);
    return own != Platform.MISSING ? own : d.base(name, method, a);
  }

  private record Constant(Drawables prototype) {}

  private static Object state(Vm vm, Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>")) return null; // the app's own state class
    if (!(self.data instanceof Constant state)) return switch (name) {
      case "newDrawable" -> a.length == 0 ? Platform.MISSING : vm.call(self, "newDrawable", a.length == 2
          ? "(Landroid/content/res/Resources;)" + BASE : "()" + BASE, a.length == 2 ? new Object[]{a[0]} : new Object[0]);
      case "canApplyTheme" -> 0;
      default -> Platform.MISSING;
    };
    return switch (name) {
      case "newDrawable" -> {
        Drawables made = state.prototype.copy();
        String type = state.prototype.peer.type;
        yield wrap(vm, type, made);
      }
      case "getChangingConfigurations" -> state.prototype.changing;
      case "canApplyTheme" -> 0;
      default -> Platform.MISSING;
    };
  }

  /** The platform class behind an app's subclass, which newDrawable makes. */
  private static String platform(Vm vm, String type) {
    while (!type.startsWith(PACKAGE)) type = vm.superType(type);
    return type;
  }

  // ---- android.graphics.drawable.Drawable ----

  private Object base(String name, String method, Object[] a) {
    switch (name) {
      case "setBounds" -> {
        int l, t, r, b;
        if (a.length == 4) { l = (int) a[0]; t = (int) a[1]; r = (int) a[2]; b = (int) a[3]; }
        else {
          Obj from = (Obj) a[0];
          l = Geometry.get(from, "left"); t = Geometry.get(from, "top"); r = Geometry.get(from, "right"); b = Geometry.get(from, "bottom");
          return vm.call(peer, "setBounds", "(IIII)V", l, t, r, b);
        }
        if (l == left && t == top && r == right && b == bottom) return null;
        left = l; top = t; right = r; bottom = b;
        if (bounds == null) bounds = vm.construct(RECT);
        Geometry.set(bounds, l, t, r, b);
        vm.call(peer, "onBoundsChange", "(" + RECT + ")V", bounds);
      }
      case "onBoundsChange" -> onBounds();
      case "getBounds", "getDirtyBounds" -> {
        if (bounds == null) {
          bounds = vm.construct(RECT);
          Geometry.set(bounds, left, top, right, bottom);
        }
        return bounds;
      }
      case "copyBounds" -> {
        Obj out = a.length == 0 ? vm.construct(RECT) : (Obj) a[0];
        Geometry.set(out, left, top, right, bottom);
        return a.length == 0 ? out : null;
      }
      case "draw" -> paint((GuestCanvas) Gfx.data(a[0]));
      case "getIntrinsicWidth" -> { return width(); }
      case "getIntrinsicHeight" -> { return height(); }
      case "getMinimumWidth", "getMinimumHeight" -> {
        return Math.max(0, (int) vm.call(peer, name.replace("Minimum", "Intrinsic"), "()I"));
      }
      case "getPadding" -> {
        int[] p = padding();
        if (p == null) Geometry.set((Obj) a[0], 0, 0, 0, 0);
        else Geometry.set((Obj) a[0], p[0], p[1], p[2], p[3]);
        return p == null || (p[0] | p[1] | p[2] | p[3]) == 0 ? 0 : 1;
      }
      case "getOpticalInsets" -> { return Geometry.insets(vm, 0, 0, 0, 0); }
      case "getOpacity" -> { return opacity(); }
      case "getOutline" -> outline((Obj) a[0]);
      case "getTransparentRegion" -> { return null; }
      case "setState" -> {
        int[] now = (int[]) a[0];
        if (Arrays.equals(states, now)) return 0;
        states = now;
        return vm.call(peer, "onStateChange", "([I)Z", (Object) now);
      }
      case "getState" -> { return states; }
      case "onStateChange" -> { return onState((int[]) a[0]) ? 1 : 0; }
      case "isStateful" -> { return stateful() ? 1 : 0; }
      case "hasFocusStateSpecified" -> { return 0; }
      case "setLevel" -> {
        if (level == (int) a[0]) return 0;
        level = (int) a[0];
        return vm.call(peer, "onLevelChange", "(I)Z", level);
      }
      case "getLevel" -> { return level; }
      case "onLevelChange" -> { return onLevel((int) a[0]) ? 1 : 0; }
      case "setLayoutDirection" -> {
        if (direction == (int) a[0]) return 0;
        direction = (int) a[0];
        return vm.call(peer, "onLayoutDirectionChanged", "(I)Z", direction);
      }
      case "getLayoutDirection" -> { return direction; }
      case "onLayoutDirectionChanged" -> { return onDirection((int) a[0]) ? 1 : 0; }
      case "setVisible" -> {
        boolean now = (int) a[0] != 0, changed = now != visible;
        visible = now;
        if (changed) invalidate();
        if (changed || (int) a[1] != 0) onVisible((int) a[1] != 0);
        return changed ? 1 : 0;
      }
      case "isVisible" -> { return visible ? 1 : 0; }
      case "setAlpha" -> {
        int v = Math.max(0, Math.min(255, (int) a[0]));
        if (v == alpha) return null;
        setAlpha(v);
        invalidate();
      }
      case "getAlpha" -> { return alpha; }
      case "setColorFilter" -> {
        if (a.length == 2) return vm.call(peer, "setColorFilter", "(Landroid/graphics/ColorFilter;)V", filter(vm, a));
        setFilter((Obj) a[0]);
        invalidate();
      }
      case "clearColorFilter" -> vm.call(peer, "setColorFilter", "(Landroid/graphics/ColorFilter;)V", (Object) null);
      case "getColorFilter" -> { return filter; }
      case "setTint" -> vm.call(peer, "setTintList", "(" + Colors.LIST + ")V", Colors.single((int) a[0]));
      case "setTintList" -> {
        setTint((Obj) a[0]);
        invalidate();
      }
      case "setTintMode" -> {
        if (method.contains("PorterDuff")) {
          // PorterDuff.Mode reaches a drawable through the BlendMode setter when the app overrides that one.
          setTintMode(a[0] == null ? Blend.SRC_IN : Blend.of(a[0]));
        } else return vm.call(peer, "setTintBlendMode", "(Landroid/graphics/BlendMode;)V", a[0]);
        invalidate();
      }
      case "setTintBlendMode" -> {
        setTintMode(a[0] == null ? Blend.SRC_IN : Blend.of(a[0]));
        invalidate();
      }
      case "setHotspot" -> hotspot(Gfx.f(a[0]), Gfx.f(a[1]));
      case "setHotspotBounds" -> hotspot((int) a[0], (int) a[1], (int) a[2], (int) a[3]);
      case "getHotspotBounds" -> Geometry.set((Obj) a[0], left, top, right, bottom);
      case "jumpToCurrentState" -> jump();
      case "setCallback" -> callback = (Obj) a[0];
      case "getCallback" -> { return callback; }
      case "invalidateSelf" -> {
        if (callback != null) vm.call(callback, "invalidateDrawable", "(" + BASE + ")V", peer);
        else vm.framework.invalidate(); // a view draws this one without having registered itself
      }
      case "scheduleSelf" -> {
        if (callback != null) vm.call(callback, "scheduleDrawable", "(" + BASE + "Ljava/lang/Runnable;J)V", peer, a[0], a[1]);
      }
      case "unscheduleSelf" -> {
        if (callback != null) vm.call(callback, "unscheduleDrawable", "(" + BASE + "Ljava/lang/Runnable;)V", peer, a[0]);
      }
      // A container is its children's callback and passes their requests on as its own.
      case "invalidateDrawable" -> invalidate();
      case "scheduleDrawable" -> vm.call(peer, "scheduleSelf", "(Ljava/lang/Runnable;J)V", a[1], a[2]);
      case "unscheduleDrawable" -> vm.call(peer, "unscheduleSelf", "(Ljava/lang/Runnable;)V", a[1]);
      case "getConstantState" -> {
        Drawables copy = shares() ? copy() : null;
        if (copy == null) return null;
        copy.vm = vm;
        copy.peer = new Obj(platform(vm, peer.type));
        copy.peer.data = copy;
        Obj state = vm.allocate(STATE);
        state.data = new Constant(copy);
        return state;
      }
      case "mutate" -> { return peer; } // state is never shared between instances here
      case "getCurrent" -> { return peer; }
      case "getChangingConfigurations" -> { return changing; }
      case "setChangingConfigurations" -> changing = (int) a[0];
      case "isAutoMirrored" -> { return mirrored() ? 1 : 0; }
      case "setAutoMirrored" -> { if ((int) a[0] != 0) throw new UnsupportedOperationException(peer.type + "." + method); }
      case "canApplyTheme" -> { return 0; } // attributes were resolved while loading
      case "applyTheme", "setDither", "setFilterBitmap" -> {} // nothing left to resolve; 8-bit output has nothing to dither
      case "isFilterBitmap" -> { return 1; }
      case "isProjected" -> { return 0; }
      case "inflate" -> inflate(DrawableXml.of(vm, a));
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** Android's Gravity.apply for a size inside a rectangle. */
  static Rectangle place(int gravity, int w, int h, Rectangle in, int direction) {
    if ((gravity & 0x800000) != 0) { // START and END
      int side = gravity & 7;
      if (side == 3 || side == 5) gravity = gravity & ~7 | (side == 3 == (direction == 1) ? 5 : 3);
    }
    Rectangle out = new Rectangle();
    int across = gravity & 7, down = gravity >> 4 & 7;
    if (across == 7) { out.x = in.x; out.width = in.width; }
    else {
      out.width = w;
      out.x = across == 3 ? in.x : across == 5 ? in.x + in.width - w : in.x + (in.width - w) / 2;
      if ((gravity & 8) != 0) clipX(out, in);
    }
    if (down == 7) { out.y = in.y; out.height = in.height; }
    else {
      out.height = h;
      out.y = down == 3 ? in.y : down == 5 ? in.y + in.height - h : in.y + (in.height - h) / 2;
      if ((gravity & 0x80) != 0) {
        int end = Math.min(out.y + out.height, in.y + in.height);
        out.y = Math.max(out.y, in.y);
        out.height = end - out.y;
      }
    }
    return out;
  }
  private static void clipX(Rectangle out, Rectangle in) {
    int end = Math.min(out.x + out.width, in.x + in.width);
    out.x = Math.max(out.x, in.x);
    out.width = end - out.x;
  }
}
