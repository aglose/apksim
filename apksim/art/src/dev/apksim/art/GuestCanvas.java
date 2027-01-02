package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.AlphaComposite;
import java.awt.BasicStroke;
import java.awt.Color;
import java.awt.Composite;
import java.awt.Graphics2D;
import java.awt.Rectangle;
import java.awt.RenderingHints;
import java.awt.Shape;
import java.awt.geom.AffineTransform;
import java.awt.geom.Arc2D;
import java.awt.geom.Area;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Path2D;
import java.awt.geom.Rectangle2D;
import java.awt.image.BufferedImage;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * A software Canvas over a pixel buffer, or a recording for RenderNode and Picture.
 *
 * Java2D rasterizes shapes and glyphs. Plain colors, text and images drawn source-over go straight to it.
 * Everything else (shaders, blend modes, color filters, blurs, antialiased clips, layers) takes one path:
 * rasterize coverage, compute source colors, then blend into the buffer the way Skia defines it,
 * dst = lerp(dst, blend(src, dst), coverage).
 */
final class GuestCanvas implements AutoCloseable {
  static final String TYPE = "Landroid/graphics/Canvas;";
  static final String DRAW = "(Landroid/graphics/Canvas;)V";

  /** The buffer behind a Graphics2D. Blending needs to read it. Copies made with create() inherit it. */
  private static final RenderingHints.Key TARGET = new RenderingHints.Key(0x61726774) {
    @Override public boolean isCompatibleValue(Object value) { return value == null || value instanceof BufferedImage; }
  };

  static Graphics2D graphics(BufferedImage image) {
    Graphics2D g = image.createGraphics();
    g.setRenderingHint(TARGET, image);
    g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
    g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
    g.setRenderingHint(RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
    return g;
  }

  /** A nonrectangular or inverted clip in device space. */
  private record Soft(Shape shape, boolean outside, Soft next) {
    boolean surrounds(Rectangle r) {
      for (Soft s = this; s != null; s = s.next) if (s.outside ? s.shape.intersects(r) : !s.shape.contains(r)) return false;
      return true;
    }
  }

  private static final class State {
    Mat matrix;      // canvas coordinates of this buffer, without the base transform
    Rectangle clip;  // device pixels
    Soft soft;
    float outerAlpha; // modulation before this save or layer
    // Set on the state that a layer returns to.
    BufferedImage layer;
    Graphics2D outer;
    BufferedImage outerTarget;
    Mat outerBase;
    int layerX, layerY;
    Ink layerInk;
    Effects.Effect effect;
    int mark; // the GPU's layers before this one

    State(Mat matrix, Rectangle clip, Soft soft) {
      this.matrix = matrix;
      this.clip = clip;
      this.soft = soft;
    }
    State copy() { return new State(new Mat(matrix), new Rectangle(clip), soft); }
  }

  final Obj peer;
  int width, height;
  private final View focus;
  private ArrayDeque<State> saved = new ArrayDeque<>();
  private List<Consumer<GuestCanvas>> log;
  private final boolean ownGraphics;
  private State state;
  private Mat base;
  private Graphics2D g;
  private BufferedImage target;
  /** Set when the GPU draws: target is then one of its layers, and there is no Graphics2D. */
  private GpuFrame frame;
  boolean letGo; // its Surface was released while it was locked
  private BufferedImage result; // where the finished frame goes, null for a canvas on a layer of another's frame
  /** Headless traversal runs callbacks only on dirty views, even when keeping their commands for a movie. */
  boolean dry;
  private MovieFrames movie;
  private float alpha = 1; // of the Graphics2D a view handed over
  private int density;
  private List<Runnable> raised; // nodes above the plane, between enableZ and disableZ
  private List<Float> heights;

  private static final List<Consumer<GuestCanvas>> DISCARD = new ArrayList<>() {
    @Override public boolean add(Consumer<GuestCanvas> op) { return false; }
  };

  static GuestCanvas traversal(int width, int height, MovieFrames movie) {
    GuestCanvas c = new GuestCanvas(RenderNodes.CANVAS, width, height, DISCARD);
    c.dry = true;
    c.movie = movie;
    return c;
  }

  boolean recordingView() { return log instanceof MovieFrames.Picture; }

  /** Record a reference even to a clean child. Playback applies its position and clip. */
  MovieFrames.Picture beginChild(Widget w) {
    if (!(log instanceof MovieFrames.Picture parent)) return null;
    MovieFrames frames = movie;
    parent.live = true; // a child has its own display list, outside the parent's onDraw
    if (frames != null) parent.add(out -> Drawing.replay(w, out, frames));
    log = DISCARD;
    return parent;
  }

  void endChild(MovieFrames.Picture parent) { if (parent != null) log = parent; }

  // A movie may still use this frame, but a later window draw needs live content.
  void liveContent() { if (log instanceof MovieFrames.Picture picture) picture.live = true; }

  private Widget rendering;

  void render(Widget w, Animations.Transform moving) {
    Widget parent = rendering;
    rendering = w;
    try { renderView(w, moving); }
    finally { rendering = parent; }
  }

  // Retain the app's drawing on a View or ViewGroup. Background, decorations, clips and
  // properties are outside onDraw. Platform widgets can also draw live surfaces,
  // selections and drawables that the dry traversal skips.
  void onDraw(Widget w) {
    if (w == rendering && (w.getClass() == Widget.class || w instanceof Group) && w.attached) {
      MovieFrames content = w.vm.framework.windows.content;
      if (dry) {
        List<Consumer<GuestCanvas>> outer = log;
        content.forget(w);
        MovieFrames.Picture picture = content.new Picture(null);
        log = picture;
        try { w.up("onDraw", DRAW, peer); }
        finally { log = outer; }
        if (!picture.live) content.keep(w, picture);
        if (outer instanceof MovieFrames.Picture capture) capture.append(picture);
        return;
      }
      if (!recording() && peer.type.equals(RenderNodes.CANVAS)) {
        MovieFrames.Picture picture = content.get(w);
        if (picture != null) { play(picture); return; }
      }
    }
    w.up("onDraw", DRAW, peer);
  }

  private void renderView(Widget w, Animations.Transform moving) {
    MovieFrames frames = movie;
    if (frames == null) { w.vRender(peer); return; }
    frames.forget(w);
    MovieFrames.Picture picture = frames.new Picture(moving);
    log = picture;
    try {
      w.vRender(peer);
      frames.keep(w, picture);
    } finally { log = DISCARD; }
  }

  /** Draw through a Graphics2D positioned at the canvas origin. This canvas disposes it when closed. */
  GuestCanvas(Graphics2D g, int width, int height, View focus) {
    this(new Obj(TYPE), g, width, height, focus);
  }

  /**
   * The canvas a window's views draw on, over a transparent image. Apps see a phone's, where drawing is recorded and
   * accelerated. With --renderer metal it is: close then throws Gpu.Failed if the GPU could not draw the frame.
   */
  static GuestCanvas window(BufferedImage image) {
    Gpu gpu = Gpu.canvas();
    if (gpu == null) return new GuestCanvas(new Obj(RenderNodes.CANVAS), graphics(image), image.getWidth(), image.getHeight(), null);
    GpuFrame frame = new GpuFrame(gpu, image.getWidth(), image.getHeight());
    GuestCanvas c = new GuestCanvas(frame.root, new Mat());
    c.result = image;
    return c;
  }

  /** Draws a whole image with {@link #window}, a second time in software if the GPU fails. */
  static void window(BufferedImage image, Consumer<GuestCanvas> draw) {
    try (GuestCanvas c = window(image)) { draw.accept(c); return; }
    catch (Gpu.Failed e) { Gpu.failed(e); }
    try (GuestCanvas c = window(image)) { draw.accept(c); }
  }

  /** On a layer of the GPU, with the transform from canvas to layer. */
  static GuestCanvas on(GpuFrame.Layer layer, Mat base) { return new GuestCanvas(layer, base); }

  private GuestCanvas(GpuFrame.Layer layer, Mat base) {
    peer = new Obj(RenderNodes.CANVAS);
    peer.data = this;
    width = layer.getWidth();
    height = layer.getHeight();
    focus = null;
    ownGraphics = false;
    this.base = base;
    frame = layer.frame;
    target = layer;
    state = new State(new Mat(), new Rectangle(0, 0, width, height), null);
  }

  /** The frame so far, in the image it is going to be in. */
  BufferedImage current() {
    if (frame == null) return target;
    frame.copy(result);
    return result;
  }

  private GuestCanvas(Obj peer, Graphics2D g, int width, int height, View focus) {
    this.peer = peer;
    this.width = width;
    this.height = height;
    this.focus = focus;
    this.g = g;
    log = null;
    ownGraphics = true;
    target = (BufferedImage) g.getRenderingHint(TARGET);
    base = new Mat(g.getTransform());
    Shape clip = g.getClip();
    Rectangle bounds = target == null ? null : new Rectangle(0, 0, target.getWidth(), target.getHeight());
    Soft soft = null;
    if (clip != null) {
      Shape device = base.map(clip);
      Rectangle r = rectangle(device);
      if (r == null) soft = new Soft(device, false, null);
      Rectangle outer = r != null ? r : device.getBounds();
      bounds = bounds == null ? outer : bounds.intersection(outer);
    }
    if (bounds == null) bounds = base.map(new Rectangle(0, 0, width, height)).getBounds();
    if (g.getComposite() instanceof AlphaComposite a) alpha = a.getAlpha();
    state = new State(new Mat(), bounds, soft);
    g.setTransform(new AffineTransform());
    peer.data = this;
  }

  /** Record drawing for later playback. Matrix, clip and save count queries still answer. */
  GuestCanvas(String type, int width, int height, List<Consumer<GuestCanvas>> log) {
    peer = new Obj(type);
    peer.data = this;
    this.width = width;
    this.height = height;
    this.log = log;
    focus = null;
    ownGraphics = false;
    base = new Mat();
    state = new State(new Mat(), new Rectangle(0, 0, width, height), null);
  }

  /** android.graphics.Canvas constructed by the app. Without a bitmap it only tracks state. */
  static void construct(Obj peer, Object bitmap) {
    if (peer.data instanceof GuestCanvas old) old.close();
    if (bitmap == null) {
      GuestCanvas c = new GuestCanvas(TYPE, 0, 0, DISCARD);
      c.state.clip = new Rectangle(0, 0, 0, 0);
      peer.data = c;
      return;
    }
    BufferedImage image = Bitmaps.image(bitmap);
    if (!Bitmaps.mutable(image)) throw new Vm.Thrown(new IllegalStateException("Immutable bitmap passed to Canvas constructor"));
    GuestCanvas c = new GuestCanvas(peer, graphics(image), image.getWidth(), image.getHeight(), null);
    c.density = Bitmaps.density(image);
  }

  static BufferedImage buffer(int w, int h) {
    if (w <= 0 || h <= 0 || (long) w * h > 33_554_432)
      throw new Vm.Thrown(new IllegalArgumentException("bad canvas size " + w + "x" + h));
    return new Bitmaps.Pixels(w, h);
  }

  boolean recording() { return log != null; }
  boolean open() { return state != null; }

  private void live() {
    if (state == null) throw new Vm.Thrown(new IllegalStateException("canvas no longer available"));
  }

  /** A Graphics2D with this canvas's transform and clip, for host drawing. The caller disposes it. */
  Graphics2D view() {
    live();
    if (g == null) throw new UnsupportedOperationException("host drawing on a recording canvas");
    Graphics2D out = (Graphics2D) g.create();
    out.setTransform(new AffineTransform());
    out.setClip(state.clip);
    for (Soft s = state.soft; s != null; s = s.next) {
      if (!s.outside) out.clip(s.shape);
      else {
        Area rest = new Area(state.clip);
        rest.subtract(new Area(s.shape));
        out.clip(rest);
      }
    }
    out.setTransform(total());
    out.setComposite(AlphaComposite.SrcOver.derive(alpha));
    return out;
  }

  @Override public void close() {
    if (state == null) return;
    while (!saved.isEmpty()) restore();
    disableZ();
    if (ownGraphics) g.dispose();
    g = null;
    movie = null;
    state = null;
    try { if (frame != null && result != null) frame.finish(result); }
    finally { java.lang.ref.Reference.reachabilityFence(this); } // see letGo
  }

  /** The app may never unlock it: then its frame on the GPU ends when the canvas is garbage. */
  void letGo() {
    letGo = true;
    if (frame != null) frame.endWith(this);
  }

  // ---- state ----

  Mat matrix() { return state.matrix; }
  private Mat total() { return new Mat(base).pre(state.matrix); }
  int saveCount() { return saved.size() + 1; }

  int save() {
    live();
    if (log != null) log.add(GuestCanvas::save);
    saved.push(state);
    state = state.copy();
    state.outerAlpha = alpha;
    return saved.size();
  }

  void restore() {
    live();
    if (saved.isEmpty()) throw new Vm.Thrown(new IllegalStateException("Underflow in restore - more restores than saves"));
    if (log != null) log.add(GuestCanvas::restore);
    State done = state;
    state = saved.pop();
    alpha = done.outerAlpha;
    if (done.layer == null) return;
    if (g != null) g.dispose();
    g = done.outer;
    target = done.outerTarget;
    base = done.outerBase;
    BufferedImage image = done.layer;
    int x = done.layerX, y = done.layerY;
    if (done.effect != null) {
      Effects.Result out = done.effect.apply(new Effects.Result(image, x, y), total());
      image = out.image();
      x = out.x();
      y = out.y();
    }
    Ink ink = done.layerInk;
    Rectangle area = new Rectangle(x, y, image.getWidth(), image.getHeight());
    Blend mode = ink.blend();
    // A mode that clears where the source is transparent covers the whole clip.
    Shape cover = mode.bounded() ? area : state.clip;
    Shading.Image source = new Shading.Image(image, "DECAL", "DECAL");
    source.filter = false;
    composite(cover, source, new Mat(AffineTransform.getTranslateInstance(x, y)), ink.color >>> 24, Blend.tone(ink.colorFilter), mode, false);
    if (frame != null) frame.done(done.mark);
    else Scratch.done(done.layer);
  }

  /** Redirect drawing to a transparent buffer until the matching restore. Bounds are canvas coordinates. */
  int saveLayer(Rectangle2D bounds, Ink ink, Effects.Effect effect) {
    live();
    Ink copy = ink == null ? new Ink() : new Ink(ink);
    if (ink == null) copy.color = 0xff000000;
    if (log != null) {
      log.add(c -> c.saveLayer(bounds, copy, effect));
      saved.push(state);
      state = state.copy();
      state.outerAlpha = alpha;
      if (bounds != null) state.clip = state.clip.intersection(outset(total().bounds(bounds)));
      return saved.size();
    }
    Mat old = total();
    Rectangle area = new Rectangle(state.clip);
    if (effect != null) {
      int margin = effect.margin(old);
      area.grow(margin, margin);
    }
    if (bounds != null) area = area.intersection(outset(old.bounds(bounds)));
    saved.push(state);
    State next = state.copy();
    next.outer = g;
    next.outerTarget = target;
    next.outerBase = base;
    next.layerInk = copy;
    next.effect = effect;
    next.outerAlpha = alpha;
    alpha = 1; // the whole layer fades when it is drawn
    if (area.isEmpty()) area = new Rectangle(area.x, area.y, 1, 1);
    next.layerX = area.x;
    next.layerY = area.y;
    if (frame != null) next.mark = frame.mark();
    next.layer = frame != null ? frame.layer(area.width, area.height) : Scratch.image(area.width, area.height);
    next.soft = null;
    next.clip = new Rectangle(0, 0, area.width, area.height);
    if (state.clip.isEmpty() && effect == null) next.clip.setSize(0, 0);
    state = next;
    target = next.layer;
    base = new Mat(AffineTransform.getTranslateInstance(-area.x, -area.y)).pre(base);
    if (frame == null) g = graphics(next.layer);
    return saved.size();
  }

  void concat(AffineTransform m) {
    live();
    if (log != null) {
      Mat copy = new Mat(m);
      log.add(c -> c.concat(copy));
    }
    state.matrix.pre(m);
  }

  /** Relative to the start of this canvas or of the recording being played. */
  void setMatrix(Mat m) {
    live();
    Mat copy = m == null ? new Mat() : new Mat(m);
    if (log != null) log.add(c -> c.setMatrix(copy));
    state.matrix = origin == null ? new Mat(copy) : new Mat(origin.matrix).pre(copy);
  }

  // Playing a Picture into another recording flattens its commands. Keep the boundaries
  // too, so a setMatrix in the inner picture uses the transform where it was placed.
  private record Origin(Mat matrix, Origin parent) {}
  private Origin origin;

  private void beginPicture() {
    if (log != null) log.add(GuestCanvas::beginPicture);
    origin = new Origin(new Mat(state.matrix), origin);
  }

  private void endPicture() {
    if (log != null) log.add(GuestCanvas::endPicture);
    origin = origin.parent;
  }

  /** What the matrix is now becomes the canvas's base transform, which getMatrix and setMatrix do not show. */
  void startHere(int width, int height) {
    live();
    base = total();
    state.matrix = new Mat();
    this.width = width;
    this.height = height;
  }

  void play(List<Consumer<GuestCanvas>> ops) {
    Origin before = origin;
    int count = saved.size();
    beginPicture();
    try { for (Consumer<GuestCanvas> op : ops) op.accept(this); }
    finally {
      while (saved.size() > count) restore();
      endPicture();
      origin = before;
    }
  }

  /** Host drawing, now or when a recording is played. */
  void host(Consumer<Graphics2D> paint) {
    if (log != null) { log.add(c -> c.host(paint)); return; }
    if (frame != null) {
      // Java2D draws it apart, then it is an image like any other.
      Rectangle area = new Rectangle(state.clip);
      if (area.isEmpty()) return;
      BufferedImage part = Scratch.image(area.width, area.height);
      Graphics2D to = graphics(part);
      to.translate(-area.x, -area.y);
      to.transform(total());
      try { paint.accept(to); } finally { to.dispose(); }
      Shading.Image source = new Shading.Image(part, "DECAL", "DECAL");
      source.filter = false;
      composite(area, source, new Mat(AffineTransform.getTranslateInstance(area.x, area.y)), 255, null, Blend.SRC_OVER, false);
      Scratch.done(part);
      return;
    }
    Graphics2D out = view();
    try { paint.accept(out); } finally { out.dispose(); }
  }

  /** Hand this canvas to a view of its own size: it sees no outer saves, and setMatrix starts from here. */
  void nested(Widget view, Animations.Transform moving) {
    live();
    ArrayDeque<State> outer = saved;
    Origin before = origin;
    int ow = width, oh = height;
    save();
    State mine = saved.peek();
    saved = new ArrayDeque<>();
    width = view.width;
    height = view.height;
    if (dry) {
      // A clean child's list can scroll or move into sight later. Cull in its own
      // viewport, with its own scroll. Ancestor transforms and clips apply at playback.
      state.matrix = new Mat();
      state.matrix.translate(-view.scrollX, -view.scrollY);
      state.clip = new Rectangle(0, 0, width, height);
      state.soft = null;
    }
    origin = new Origin(new Mat(state.matrix), before);
    try { render(view, moving); }
    finally {
      if (state != null) {
        while (!saved.isEmpty()) restore();
        saved = outer;
        origin = before;
        width = ow;
        height = oh;
        while (saved.contains(mine)) restore();
      }
    }
  }

  private static Rectangle outset(Rectangle2D r) {
    int x = (int) Math.floor(r.getMinX() + 1e-3), y = (int) Math.floor(r.getMinY() + 1e-3);
    return new Rectangle(x, y, (int) Math.ceil(r.getMaxX() - 1e-3) - x, (int) Math.ceil(r.getMaxY() - 1e-3) - y);
  }

  /** Pixel bounds of an axis-aligned rectangle, or null for any other shape. */
  private static Rectangle rectangle(Shape s) {
    if (!(s instanceof Rectangle2D)) {
      Rectangle2D b = s.getBounds2D();
      double[] p = new double[6];
      int corners = 0;
      for (var it = s.getPathIterator(null); !it.isDone(); it.next()) {
        int kind = it.currentSegment(p);
        if (kind == java.awt.geom.PathIterator.SEG_CLOSE) continue;
        if (kind > java.awt.geom.PathIterator.SEG_LINETO || ++corners > 5) return null;
        if (p[0] != b.getMinX() && p[0] != b.getMaxX() || p[1] != b.getMinY() && p[1] != b.getMaxY()) return null;
      }
      if (corners < 4 || !s.contains(b.getCenterX(), b.getCenterY()) || !new Area(s).isRectangular()) return null;
      s = b;
    }
    Rectangle2D r = (Rectangle2D) s;
    int x = (int) Math.floor(r.getMinX() + .5), y = (int) Math.floor(r.getMinY() + .5);
    return new Rectangle(x, y, (int) Math.floor(r.getMaxX() + .5) - x, (int) Math.floor(r.getMaxY() + .5) - y);
  }

  boolean clip(Shape local, String op) {
    live();
    if (log != null) {
      Shape copy = copy(local);
      log.add(c -> c.clip(copy, op));
    }
    Shape device = total().map(local);
    boolean inverse = local instanceof Paths.Trace t && t.inverse;
    switch (op) {
      case "INTERSECT", "DIFFERENCE" -> {
        boolean outside = inverse != op.equals("DIFFERENCE");
        Rectangle r = rectangle(device);
        if (outside) {
          if (!device.getBounds2D().isEmpty()) state.soft = new Soft(r == null ? copy(device) : r, true, state.soft);
          if (r != null && r.contains(state.clip)) state.clip = new Rectangle(state.clip.x, state.clip.y, 0, 0);
        } else {
          state.clip = state.clip.intersection(r != null ? r : outset(device.getBounds2D()));
          if (r == null) state.soft = new Soft(copy(device), false, state.soft);
        }
        if (state.clip.isEmpty()) state.clip.setSize(0, 0);
      }
      default -> {
        // Operators that can grow a clip, removed for apps targeting Android 9 and later.
        Area now = new Area(state.clip);
        for (Soft s = state.soft; s != null; s = s.next) {
          if (s.outside) now.subtract(new Area(s.shape));
          else now.intersect(new Area(s.shape));
        }
        Paths.combine(now, new Area(device), op);
        now.intersect(new Area(target == null ? new Rectangle(0, 0, width, height)
            : new Rectangle(0, 0, target.getWidth(), target.getHeight())));
        state.clip = outset(now.getBounds2D());
        state.soft = now.isRectangular() ? null : new Soft(now, false, null);
      }
    }
    return !state.clip.isEmpty();
  }

  private static Shape copy(Shape s) {
    if (s instanceof Paths.Trace t) return t.copy();
    if (s instanceof Path2D p) return new Path2D.Double(p);
    return s instanceof Rectangle2D r ? (Rectangle2D) r.clone() : s instanceof Area a ? new Area(a) : s;
  }

  Rectangle clipBounds() {
    if (state.clip.isEmpty()) return new Rectangle();
    Mat inverse = total().inverse();
    return inverse == null ? new Rectangle() : outset(inverse.bounds(state.clip));
  }

  boolean rejects(Rectangle2D local) {
    if (state.clip.isEmpty()) return true;
    return !total().bounds(local).intersects(state.clip);
  }

  // ---- paint ----

  static final class Ink {
    static final int FILTER = 2, DITHER = 4, LINEAR = 64, SUBPIXEL = 128;
    int color = 0xff000000, bits = 0x502; // the flag bits that have no field here, with Android's defaults
    long wide; // Keep a non-sRGB paint until the destination space is known.
    long packed() { return (wide & 63) != 0 ? wide : Tones.pack(color); }
    boolean aa, underline, strike, fakeBold;
    int style; // FILL, STROKE, FILL_AND_STROKE
    float width, miter = 4, textSize = 12, scaleX = 1, skewX, letterSpacing, wordSpacing;
    int cap, join, align, hinting = 1, startHyphen, endHyphen, edges; // cap and join number as in BasicStroke, align as Paint.Align
    boolean elegant;
    Obj mask, xfer, blendMode, colorFilter, shader, pathEffect, typeface;
    String features, variations;
    Object locale;
    float shadowRadius, shadowX, shadowY;
    int shadowColor;

    Ink() {}
    Ink(int color) { this.color = color; aa = true; }
    Ink(Ink s) {
      wide = s.wide; color = s.color; bits = s.bits; aa = s.aa; underline = s.underline; strike = s.strike; fakeBold = s.fakeBold;
      style = s.style; width = s.width; miter = s.miter; textSize = s.textSize; scaleX = s.scaleX; skewX = s.skewX;
      letterSpacing = s.letterSpacing; wordSpacing = s.wordSpacing; cap = s.cap; join = s.join; align = s.align; hinting = s.hinting;
      startHyphen = s.startHyphen; endHyphen = s.endHyphen; edges = s.edges;
      elegant = s.elegant; mask = s.mask; xfer = s.xfer; blendMode = s.blendMode; colorFilter = s.colorFilter;
      shader = s.shader; pathEffect = s.pathEffect; typeface = s.typeface; features = s.features; variations = s.variations;
      locale = s.locale; shadowRadius = s.shadowRadius; shadowX = s.shadowX; shadowY = s.shadowY; shadowColor = s.shadowColor;
    }

    int flags() { return bits | (aa ? 1 : 0) | (underline ? 8 : 0) | (strike ? 16 : 0) | (fakeBold ? 32 : 0); }
    void flags(int all) {
      bits = all & ~57;
      aa = (all & 1) != 0;
      underline = (all & 8) != 0;
      strike = (all & 16) != 0;
      fakeBold = (all & 32) != 0;
    }
    int flag(int bit) { return (bits & bit) != 0 ? 1 : 0; }
    void flag(int bit, Object on) { bits = (int) on != 0 ? bits | bit : bits & ~bit; }

    Blend blend() { return xfer != null ? (Blend) xfer.data : blendMode != null ? Blend.of(blendMode) : Blend.SRC_OVER; }

    BasicStroke stroke(float width) { return new BasicStroke(width, cap, join, Math.max(1, miter)); }
  }

  static Ink ink(Object paint) {
    if (paint == null) throw new Vm.Thrown(new NullPointerException("paint"));
    return (Ink) ((Obj) paint).data;
  }

  /** Fill or stroke a shape in canvas coordinates according to the paint. */
  void draw(Shape shape, Ink ink) {
    live();
    if (log != null) {
      Shape s = copy(shape);
      Ink k = new Ink(ink);
      log.add(c -> c.draw(s, k));
      return;
    }
    if (state.clip.isEmpty()) return;
    Mat t = total();
    // A stamp turns a stroke into a fill. Keep the recorded paint intact for the next playback.
    if (ink.pathEffect != null) {
      ink = new Ink(ink);
      shape = Paths.effect(shape, ink);
    }
    if (ink.style == 0) {
      boolean inverse = shape instanceof Paths.Trace trace && trace.inverse;
      Shape device = t.map(shape);
      if (inverse) {
        Area rest = new Area(state.clip);
        rest.subtract(new Area(device));
        device = rest;
      } else if (!ink.aa && device instanceof Rectangle2D r) {
        // Hard edges fall on the nearest pixel boundary, halves outward to the right and down.
        int l = (int) Math.floor(r.getX() + .5), top = (int) Math.floor(r.getY() + .5);
        device = new Rectangle(l, top, (int) Math.floor(r.getMaxX() + .5) - l, (int) Math.floor(r.getMaxY() + .5) - top);
      }
      fill(shape, device, ink, t);
    }
    else if (ink.style == 1) fill(shape, outline(shape, ink, t), ink, t);
    else {
      Area both = new Area(t.map(shape));
      both.add(new Area(outline(shape, ink, t)));
      fill(shape, both, ink, t);
    }
  }

  private static Shape outline(Shape shape, Ink ink, Mat t) {
    if (ink.pathEffect != null && Paths.dashed(ink)) return t.map(Paths.dash(shape, ink, ink.width));
    // Zero width is a hairline of one device pixel under any scale.
    if (ink.width <= 0) return ink.stroke(1).createStrokedShape(t.map(shape));
    return t.map(ink.stroke(ink.width).createStrokedShape(shape));
  }

  private void fill(Shape local, Shape device, Ink ink, Mat t) {
    if (ink.shadowRadius > 0 && ink.shadowColor >>> 24 != 0) {
      // The shadow of an opaque paint uses the shadow's alpha, otherwise the paint's.
      int a = ink.shadowColor >>> 24 == 255 ? ink.color >>> 24 : ink.shadowColor >>> 24;
      double x, y, determinant;
      if (t.perspective()) {
        // The projected offset varies across the shape. Sample at its center, including the
        // perspective divide, so translating a tilted view cannot change its shadow.
        Rectangle2D bounds = local.getBounds2D();
        double u = bounds.getCenterX(), v = bounds.getCenterY();
        double cx = t.mapX(u, v), cy = t.mapY(u, v);
        x = t.mapX(u + ink.shadowX, v + ink.shadowY) - cx;
        y = t.mapY(u + ink.shadowX, v + ink.shadowY) - cy;
        determinant = (t.mapX(u + 1, v) - cx) * (t.mapY(u, v + 1) - cy)
            - (t.mapX(u, v + 1) - cx) * (t.mapY(u + 1, v) - cy);
      } else {
        x = t.getScaleX() * ink.shadowX + t.getShearX() * ink.shadowY;
        y = t.getShearY() * ink.shadowX + t.getScaleY() * ink.shadowY;
        determinant = t.getDeterminant();
      }
      Shape moved = AffineTransform.getTranslateInstance(x, y).createTransformedShape(device);
      double scale = Math.sqrt(Math.abs(determinant));
      mask(moved, (float) (ink.shadowRadius * scale * .57735 + .5), "NORMAL", new Ink(a << 24 | ink.shadowColor & 0xffffff), null, null);
    }
    if (ink.mask != null) {
      Effects.Blur blur = (Effects.Blur) ink.mask.data;
      double scale = Math.sqrt(Math.abs(t.getDeterminant()));
      mask(device, (float) (blur.radius() * scale * .57735 + .5), blur.style(), ink, Shading.of(ink.shader), t);
      return;
    }
    if (ink.shader == null) solid(device, ink, Blend.tone(ink.colorFilter));
    else composite(device, Shading.of(ink.shader), t, ink.color >>> 24, Blend.tone(ink.colorFilter), ink.blend(), ink.aa);
  }

  private int faded(int argb) { return alpha == 1 ? argb : Math.round((argb >>> 24) * alpha) << 24 | argb & 0xffffff; }

  private boolean formatted() {
    return target instanceof Bitmaps.Pixels p && (p.needsFit() || p.drawingSpace() != 0);
  }

  /** Solid paint through a coverage mask, including a bitmap stencil or a blurred edge. */
  private void solid(Rectangle area, int[] mask, Ink ink, Blend.Tone tone) {
    int color = tone == null ? ink.color : tone.color(ink.color);
    Blend mode = ink.blend();
    if (target instanceof Bitmaps.Pixels p && p.drawingSpace() != 0) {
      Tones.Value value = (tone == null ? Tones.value(ink.packed()) : Tones.value(color)).convert(p.drawingSpace());
      if (p.config.equals("RGBA_F16") && (mode == Blend.SRC || mode == Blend.SRC_OVER)) {
        int[] cover = clipped(area, mask);
        p.fillHalf(area, cover, value, alpha, mode);
        if (cover != mask) Scratch.give(cover);
        return;
      }
      color = value.channels();
    }
    blend(area, mask, null, null, color, null, mode);
  }

  private void solid(Shape device, Ink ink, Blend.Tone tone) {
    if (formatted()) {
      Rectangle area = outset(device.getBounds2D()).intersection(state.clip);
      if (area.isEmpty()) return;
      int[] mask = device instanceof Rectangle r && r.contains(area) ? null : borrowed(device, area, ink.aa);
      solid(area, mask, ink, tone);
      Scratch.give(mask);
      return;
    }
    int color = tone == null ? ink.color : tone.color(ink.color);
    Blend mode = ink.blend();
    if (mode == Blend.SRC && color >>> 24 == 255 && alpha == 1) mode = Blend.SRC_OVER;
    if (mode == Blend.SRC_OVER && frame == null) {
      int argb = faded(color);
      if (argb >>> 24 == 0) return;
      Rectangle bounds = device.getBounds();
      bounds.grow(1, 1);
      if (state.soft == null || state.soft.surrounds(bounds.intersection(state.clip))) {
        g.setTransform(IDENTITY);
        g.setClip(state.clip);
        g.setComposite(AlphaComposite.SrcOver);
        g.setColor(new Color(argb, true));
        if (device instanceof Rectangle2D r && r.getX() == Math.rint(r.getX()) && r.getY() == Math.rint(r.getY())
            && r.getWidth() == Math.rint(r.getWidth()) && r.getHeight() == Math.rint(r.getHeight())) {
          Rectangle whole = r.getBounds().intersection(state.clip);
          if (!whole.isEmpty()) g.fillRect(whole.x, whole.y, whole.width, whole.height);
          return;
        }
        antialias(g, ink.aa);
        g.fill(device);
        return;
      }
    }
    composite(device, null, null, color, null, mode, ink.aa);
  }

  private static final AffineTransform IDENTITY = new AffineTransform();

  private static void antialias(Graphics2D g, boolean on) {
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, on ? RenderingHints.VALUE_ANTIALIAS_ON : RenderingHints.VALUE_ANTIALIAS_OFF);
  }

  // ---- general blending ----

  /** Coverage 0..255 of a device shape over an area, row by row. */
  private static int[] coverage(Shape device, Rectangle area, boolean aa) {
    return coverage(device, area, aa, new int[area.width * area.height]);
  }

  /** The same in an array from Scratch, which can be longer than the area. The caller gives it back. */
  private static int[] borrowed(Shape device, Rectangle area, boolean aa) {
    return coverage(device, area, aa, Scratch.take(area.width * area.height));
  }

  private static int[] coverage(Shape device, Rectangle area, boolean aa, int[] mask) {
    BufferedImage image = Scratch.over(mask, area.width, area.height);
    Graphics2D g = image.createGraphics();
    g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
    antialias(g, aa);
    g.translate(-area.x, -area.y);
    g.setColor(Color.WHITE);
    g.fill(device);
    g.dispose();
    for (int i = 0, n = area.width * area.height; i < n; i++) mask[i] >>>= 24;
    return mask;
  }

  /** Paint = a solid straight color when shading is null, else a shader modulated by alpha. */
  private void composite(Shape device, Shading shading, Mat t, int paint, Blend.Tone tone, Blend mode, boolean aa) {
    Rectangle area = outset(device.getBounds2D()).intersection(state.clip);
    if (area.isEmpty()) return;
    Rectangle whole = device instanceof Rectangle r ? r : frame != null && device instanceof Rectangle2D r && whole(r) ? r.getBounds() : null;
    if (frame != null && (whole == null || !whole.contains(area)) && plain(area)) {
      Rectangle all = outset(device.getBounds2D());
      if (kept(area, all.x, all.y, all.width, all.height, () -> MaskKey.of(device, all, aa ? 0 : -1, ""), () -> borrowed(device, all, aa), shading, t, paint, tone, mode)) return;
    }
    int[] mask = whole != null && whole.contains(area) ? null : borrowed(device, area, aa);
    blend(area, mask, shading, t, paint, tone, mode);
    Scratch.give(mask);
  }

  /** Whether no clip but the rectangle cuts into an area. */
  private boolean plain(Rectangle area) {
    for (Soft s = state.soft; s != null; s = s.next) if (s.outside ? s.shape.intersects(area) : !s.shape.contains(area)) return false;
    return true;
  }

  /** On the GPU: draws with coverage from an earlier time, if there is any. The key and the mask have nothing to do with where it is. */
  private boolean kept(Rectangle area, int x, int y, int w, int h, java.util.function.Supplier<Object> key, java.util.function.Supplier<int[]> mask,
                       Shading shading, Mat t, int paint, Blend.Tone tone, Blend mode) {
    if ((long) w * h > Gpu.COVER) return false;
    Gpu.Cover cover = frame.cover(key.get(), w, h, mask);
    if (cover != null) frame.draw((GpuFrame.Layer) target, area, null, cover, x, y, shading, t, paint, alpha, tone, mode);
    return cover != null;
  }

  /** Text, by the part of its place that its pixels depend on. */
  private record TextKey(java.awt.font.GlyphVector glyphs, double a, double b, double c, double d, long x, long y, Rectangle at) {
    @Override public boolean equals(Object o) { // a vector's own equals compares every glyph
      return o instanceof TextKey k && k.glyphs == glyphs && k.a == a && k.b == b && k.c == c && k.d == d && k.x == x && k.y == y && k.at.equals(at);
    }
    @Override public int hashCode() { return System.identityHashCode(glyphs) * 31 + Double.hashCode(a + 3 * b) + Long.hashCode(x * 1031 + y); }
  }
  private record ShadeKey(double l, double t, double r, double b, double radius, double fade, double most) {}

  private static boolean whole(Rectangle2D r) {
    return r.getX() == Math.rint(r.getX()) && r.getY() == Math.rint(r.getY()) && r.getWidth() == Math.rint(r.getWidth()) && r.getHeight() == Math.rint(r.getHeight());
  }

  private void blend(Rectangle area, int[] mask, Shading shading, Mat t, int paint, Blend.Tone tone, Blend mode) {
    if (target == null) {
      // A Graphics2D from outside: compose this one drawing apart, then lay it over.
      if (mode != Blend.SRC_OVER) throw new UnsupportedOperationException("blend mode " + mode + " without a pixel buffer");
      BufferedImage part = buffer(area.width, area.height);
      Graphics2D to = g;
      Mat moved = t == null ? null : new Mat(AffineTransform.getTranslateInstance(-area.x, -area.y)).pre(t);
      State here = state;
      float faded = alpha;
      try {
        target = part;
        alpha = 1;
        state = new State(new Mat(), new Rectangle(0, 0, area.width, area.height), null);
        blend(state.clip, mask, shading, moved, paint, tone, mode);
      } finally {
        target = null;
        alpha = faded;
        state = here;
      }
      to.setTransform(IDENTITY);
      to.setClip(state.clip);
      for (Soft s = state.soft; s != null; s = s.next) if (!s.outside) to.clip(s.shape);
      to.setComposite(AlphaComposite.SrcOver.derive(alpha));
      to.drawImage(part, area.x, area.y, null);
      return;
    }
    int[] cover = clipped(area, mask);
    lay(area, cover, shading, t, paint, tone, mode);
    if (target instanceof Bitmaps.Pixels p && p.needsFit()) p.finish(area, cover);
    if (cover != mask) Scratch.give(cover);
  }

  /** Apply soft clips in place, borrowing storage if the drawing was a solid rectangle. */
  private int[] clipped(Rectangle area, int[] mask) {
    for (Soft s = state.soft; s != null; s = s.next) {
      if (s.outside ? !s.shape.intersects(area) : s.shape.contains(area)) continue;
      int[] clip = borrowed(s.shape, area, true);
      int count = area.width * area.height;
      if (s.outside) for (int i = 0; i < count; i++) clip[i] = 255 - clip[i];
      if (mask == null) mask = clip;
      else {
        for (int i = 0; i < count; i++) mask[i] = Blend.mul(mask[i], clip[i]);
        Scratch.give(clip);
      }
    }
    return mask;
  }

  /** The pixels of the target under a mask. */
  private void lay(Rectangle area, int[] mask, Shading shading, Mat t, int paint, Blend.Tone tone, Blend mode) {
    if (frame != null) {
      frame.draw((GpuFrame.Layer) target, area, mask, shading, t, paint, alpha, tone, mode);
      return;
    }
    int[] pixels = Bitmaps.pixels(target);
    boolean opaque = target.getType() == BufferedImage.TYPE_INT_RGB;
    int stride = target.getWidth(), n = area.width;
    int solid = 0, fade = Math.round((shading == null ? 255 : paint) * alpha);
    Mat inverse = null;
    double dx = 0, dy = 0;
    if (shading == null) {
      solid = Blend.scale(Blend.premultiply(paint), fade);
    } else {
      Mat device = shading.local == null ? t : new Mat(t).pre(shading.local);
      inverse = device.inverse();
      if (inverse == null) return;
      dx = inverse.getScaleX();
      dy = inverse.getShearY();
    }
    // An AGSL program over more than a few pixels is worth the way to the GPU and back.
    Gpu gpu = shading != null && area.width * area.height >= 4096 && shading.heavy() ? Gpu.get() : null;
    int[] colors = gpu == null ? null : GpuFrame.colors(gpu, shading, inverse, area);
    double stepX = dx, stepY = dy;
    int fromSpace = shading instanceof Shading.Image image ? Bitmaps.drawingSpace(image.image) : 0;
    int toSpace = Bitmaps.drawingSpace(target);
    int plain = solid, faded = fade;
    int[] cover = mask;
    Mat back = inverse;
    if (shading == null && mode == Blend.SRC_OVER) {
      int[] tones = new int[256];
      for (int i = 0; i < 256; i++) tones[i] = Blend.scale(solid, i);
      int base = opaque ? 0xff000000 : 0;
      for (int y = 0, m = 0; y < area.height; y++) for (int x = 0, at = (area.y + y) * stride + area.x; x < n; x++, at++, m++) {
        int p = tones[mask == null ? 255 : mask[m]];
        if (p != 0) pixels[at] = Blend.plus(p, Blend.scale(pixels[at] | base, 255 - (p >>> 24)));
      }
      return;
    }
    java.util.function.IntConsumer line = y -> {
      // The GPU's colors are this frame's own and are changed where they are.
      int[] row = colors != null ? colors : new int[n];
      int from = colors != null ? y * n : 0;
      if (shading == null) java.util.Arrays.fill(row, plain);
      else {
        double px = area.x + .5, py = area.y + y + .5;
        if (colors != null) {} // they are there
        else if (!back.perspective()) shading.span(back.mapX(px, py), back.mapY(px, py), stepX, stepY, n, row);
        else for (int x = 0; x < n; x++) row[x] = shading.at(back.mapX(px + x, py), back.mapY(px + x, py));
        if (fromSpace != toSpace) for (int x = 0; x < n; x++)
          row[from + x] = Bitmaps.recolor(row[from + x], fromSpace, toSpace);
        if (tone != null || faded != 255) for (int x = 0; x < n; x++) {
          int c = row[from + x];
          // The paint's alpha applies to the shader before the color filter sees it.
          if (faded != 255) c = Blend.scale(c, faded);
          row[from + x] = tone == null ? c : tone.apply(c);
        }
      }
      int at = (area.y + y) * stride + area.x, m = y * n;
      if (mode == Blend.SRC_OVER) {
        for (int x = 0; x < n; x++) {
          int c = cover == null ? 255 : cover[m + x];
          if (c == 0) continue;
          int p = c == 255 ? row[from + x] : Blend.scale(row[from + x], c);
          int rest = 255 - (p >>> 24);
          if (rest == 0) pixels[at + x] = p;
          else if (p != 0) pixels[at + x] = Blend.plus(p, Blend.scale(opaque ? pixels[at + x] | 0xff000000 : pixels[at + x], rest));
        }
        return;
      }
      for (int x = 0; x < n; x++) {
        int c = cover == null ? 255 : cover[m + x];
        if (c == 0) continue;
        int d = opaque ? pixels[at + x] | 0xff000000 : pixels[at + x];
        pixels[at + x] = Blend.lerp(d, mode.mix(row[from + x], d), c);
      }
    };
    if (shading != null && shading.heavy()) Shader.rows(area.height, n, line);
    else for (int y = 0; y < area.height; y++) line.accept(y);
    Scratch.give(colors);
  }

  /** The blurred masks of the last frames: the shadows of a screen are mostly those of the one before. */
  private static final Map<MaskKey, byte[]> MASKS = new java.util.LinkedHashMap<>(16, .75f, true);
  private static int maskBytes;

  /** A shape and the part of its blur that is wanted, both from the shape's own corner. */
  private record MaskKey(java.nio.DoubleBuffer path, Rectangle area, int radius, String style) {
    static MaskKey of(Shape device, Rectangle area, int radius, String style) {
      Rectangle from = device.getBounds();
      double[] all = new double[64], point = new double[6];
      int n = 0;
      var path = device.getPathIterator(AffineTransform.getTranslateInstance(-from.x, -from.y));
      for (all[n++] = path.getWindingRule(); !path.isDone(); path.next()) {
        int kind = path.currentSegment(point);
        if (n + 7 > all.length) all = java.util.Arrays.copyOf(all, 2 * all.length);
        all[n++] = kind;
        for (int i = 0, count = kind == 4 ? 0 : kind == 3 ? 6 : kind == 2 ? 4 : 2; i < count; i++) all[n++] = Math.rint(point[i] * 1024) / 1024;
      }
      return new MaskKey(java.nio.DoubleBuffer.wrap(java.util.Arrays.copyOf(all, n)), new Rectangle(area.x - from.x, area.y - from.y, area.width, area.height), radius, style);
    }
  }

  private static byte[] blurred(Shape device, Rectangle area, int r, String style) {
    int[] sharp = null, mask;
    int step = Math.min(16, r / 4); // a wide blur looks the same from fewer samples
    if (step > 1) {
      if (!style.equals("NORMAL")) sharp = coverage(device, area, true);
      Rectangle few = new Rectangle(0, 0, area.width / step + 2, area.height / step + 2);
      AffineTransform shrink = AffineTransform.getScaleInstance(1. / step, 1. / step);
      shrink.translate(-area.x, -area.y);
      int box = Math.round((float) r / step);
      mask = Effects.stretch(Effects.blur(coverage(shrink.createTransformedShape(device), few, true), few.width, few.height, box, box), few.width, step, area.width, area.height);
    } else {
      sharp = coverage(device, area, true);
      mask = Effects.blur(sharp.clone(), area.width, area.height, r, r);
    }
    if (!style.equals("NORMAL")) for (int i = 0; i < mask.length; i++) mask[i] = Effects.masked(style, mask[i], sharp[i]);
    byte[] out = new byte[mask.length];
    for (int i = 0; i < out.length; i++) out[i] = (byte) mask[i];
    return out;
  }

  /** Fill a blurred mask of the shape. */
  private void mask(Shape device, float sigma, String style, Ink ink, Shading shading, Mat t) {
    int r = Math.max(1, Math.min(256, Math.round(sigma * 1.0f)));
    Rectangle area = device.getBounds();
    area.grow(r * 3 + 2, r * 3 + 2);
    // Keep the penumbra of off-screen parts, but bound the work to what can reach the clip.
    Rectangle near = new Rectangle(state.clip);
    near.grow(r * 3 + 2, r * 3 + 2);
    area = area.intersection(near);
    if (area.isEmpty() || !area.intersects(state.clip)) return;
    var key = MaskKey.of(device, area, r, style);
    byte[] mask;
    synchronized (MASKS) {
      mask = MASKS.get(key);
      if (mask == null) {
        MASKS.put(key, mask = blurred(device, area, r, style));
        maskBytes += mask.length;
        for (var i = MASKS.values().iterator(); maskBytes > 6 << 20 && i.hasNext();) {
          byte[] oldest = i.next();
          if (oldest == mask) break;
          maskBytes -= oldest.length;
          i.remove();
        }
      }
    }
    Rectangle visible = area.intersection(state.clip);
    int[] cut = new int[visible.width * visible.height];
    for (int y = 0, i = 0; y < visible.height; y++)
      for (int x = 0, at = (visible.y - area.y + y) * area.width + visible.x - area.x; x < visible.width; x++) cut[i++] = mask[at++] & 255;
    Blend.Tone tone = Blend.tone(ink.colorFilter);
    if (shading == null) solid(visible, cut, ink, tone);
    else blend(visible, cut, shading, t, ink.color >>> 24, tone, ink.blend());
  }

  // Three moving averages approximate a Gaussian alpha mask, for drawing that has only a Graphics2D.
  static void blur(Graphics2D out, Shape shape, float radius, int color) {
    try (GuestCanvas c = new GuestCanvas((Graphics2D) out.create(), 0, 0, null)) {
      Ink ink = new Ink(color);
      Mat t = c.total();
      c.mask(t.map(shape), Math.max(1, radius * .57735f), "NORMAL", ink, null, null);
    }
  }

  // ---- images ----

  /** Draw part of an image into a rectangle of canvas coordinates. */
  void image(BufferedImage image, Rectangle2D src, Rectangle2D dst, Ink ink) {
    live();
    Ink k = ink == null ? PLAIN : ink;
    if (log != null) {
      Ink copy = new Ink(k);
      if (log instanceof MovieFrames.Picture picture) picture.image(image);
      log.add(c -> c.image(image, src, dst, copy));
      return;
    }
    if (dst.isEmpty() || src.isEmpty() || state.clip.isEmpty()) return;
    Mat t = total(), fit = new Mat();
    fit.translate(dst.getX(), dst.getY());
    fit.scale(dst.getWidth() / src.getWidth(), dst.getHeight() / src.getHeight());
    fit.translate(-src.getX(), -src.getY());
    Mat all = new Mat(t).pre(fit);
    boolean mask = Bitmaps.alphaOnly(image);
    Rectangle area = outset(t.bounds(dst));
    area.grow(1, 1);
    boolean whole = src.getX() == 0 && src.getY() == 0 && src.getWidth() == image.getWidth() && src.getHeight() == image.getHeight();
    if (frame == null && !formatted() && Bitmaps.drawingSpace(image) == 0 && !mask && whole && k.blend() == Blend.SRC_OVER
        && k.colorFilter == null && k.mask == null && k.shadowRadius == 0 && !all.perspective()
        && (state.soft == null || state.soft.surrounds(area.intersection(state.clip)))) {
      float a = (k.color >>> 24) / 255f * alpha;
      if (a <= 0) return;
      g.setTransform(IDENTITY);
      g.setClip(state.clip);
      g.setComposite(AlphaComposite.SrcOver.derive(a));
      boolean plain = all.getScaleX() == 1 && all.getScaleY() == 1 && all.getShearX() == 0 && all.getShearY() == 0
          && all.getTranslateX() == Math.rint(all.getTranslateX()) && all.getTranslateY() == Math.rint(all.getTranslateY());
      if (plain) {
        g.drawImage(image, (int) all.getTranslateX(), (int) all.getTranslateY(), null);
        return;
      }
    }
    Shape cover = t.map(dst);
    Shading.Image source = new Shading.Image(image, "CLAMP", "CLAMP");
    source.filter = k.flag(Ink.FILTER) != 0;
    if (mask) {
      // An alpha bitmap is a stencil for the paint's color or shader.
      Rectangle bounds = outset(cover.getBounds2D()).intersection(state.clip);
      if (bounds.isEmpty()) return;
      Mat inverse = all.inverse();
      if (inverse == null) return;
      int[] stencil = borrowed(cover, bounds, k.aa);
      for (int i = 0, n = bounds.width * bounds.height; i < n; i++) if (stencil[i] != 0) {
        double x = bounds.x + i % bounds.width + .5, y = bounds.y + i / bounds.width + .5;
        stencil[i] = Blend.mul(stencil[i], source.at(inverse.mapX(x, y), inverse.mapY(x, y)) >>> 24);
      }
      Blend.Tone tone = Blend.tone(k.colorFilter);
      if (k.shader == null) solid(bounds, stencil, k, tone);
      else blend(bounds, stencil, Shading.of(k.shader), t, k.color >>> 24, tone, k.blend());
      Scratch.give(stencil);
      return;
    }
    composite(snap(cover, k), source, all, k.color >>> 24, Blend.tone(k.colorFilter), k.blend(), k.aa);
  }
  private static final Ink PLAIN = new Ink();
  static { PLAIN.flag(Ink.FILTER, 0); } // no paint, no filtering

  // Without antialiasing, a pixel is covered when its center is. That is a whole-pixel rectangle.
  private static Shape snap(Shape cover, Ink ink) {
    if (!(cover instanceof Rectangle2D) && !(cover instanceof Path2D) || ink.aa) return cover;
    Rectangle r = rectangle(cover);
    return r == null ? cover : r;
  }

  void image(BufferedImage image, AffineTransform m, Ink ink) {
    save();
    try {
      concat(m);
      Rectangle r = new Rectangle(0, 0, image.getWidth(), image.getHeight());
      image(image, r, r, ink);
    } finally { restore(); }
  }

  // ---- triangles ----

  private void triangles(int mode, float[] v, int from, int count, float[] tex, int texFrom, int[] colors, int colorFrom,
                         short[] indices, int indexFrom, int indexCount, Ink ink) {
    int n = indices == null ? count / 2 : indexCount;
    int step = mode == 0 ? 3 : 1;
    for (int i = 0; i + 2 < n; i += step) {
      int[] p = {mode == 2 ? 0 : i, i + 1, i + 2};
      for (int k = 0; k < 3; k++) if (indices != null) p[k] = indices[indexFrom + p[k]] & 0xffff;
      float[] xy = new float[6], uv = new float[6];
      for (int k = 0; k < 3; k++) {
        xy[2 * k] = v[from + 2 * p[k]];
        xy[2 * k + 1] = v[from + 2 * p[k] + 1];
        if (tex != null) {
          uv[2 * k] = tex[texFrom + 2 * p[k]];
          uv[2 * k + 1] = tex[texFrom + 2 * p[k] + 1];
        }
      }
      triangle(xy, tex == null ? null : uv, colors == null ? null
          : new int[]{colors[colorFrom + p[0]], colors[colorFrom + p[1]], colors[colorFrom + p[2]]}, ink);
    }
  }

  private void triangle(float[] p, float[] uv, int[] colors, Ink ink) {
    Path2D path = new Path2D.Float();
    path.moveTo(p[0], p[1]);
    path.lineTo(p[2], p[3]);
    path.lineTo(p[4], p[5]);
    path.closePath();
    double x0 = p[0], y0 = p[1], ax = p[2] - x0, ay = p[3] - y0, bx = p[4] - x0, by = p[5] - y0, det = ax * by - bx * ay;
    if (det == 0) return;
    Shading paint = ink.shader == null ? null : Shading.of(ink.shader);
    if (colors == null && paint == null) { draw(path, ink); return; }
    Shading mixed = new Shading() {
      @Override int at(double x, double y) {
        double u = ((x - x0) * by - (y - y0) * bx) / det, w = ((y - y0) * ax - (x - x0) * ay) / det, r = 1 - u - w;
        int texel = 0;
        if (paint != null) texel = uv == null ? paint.sample(x, y)
            : paint.sample(uv[0] * r + uv[2] * u + uv[4] * w, uv[1] * r + uv[3] * u + uv[5] * w);
        if (colors == null) return texel;
        int c = 0;
        for (int s = 24; s >= 0; s -= 8) {
          double v = (colors[0] >>> s & 255) * r + (colors[1] >>> s & 255) * u + (colors[2] >>> s & 255) * w;
          c |= (int) Math.min(255, Math.max(0, v + .5)) << s;
        }
        c = Blend.premultiply(c);
        return paint == null ? c : Blend.MODULATE.mix(c, texel);
      }
    };
    Obj shader = new Obj("Landroid/graphics/Shader;");
    shader.data = mixed;
    Ink copy = new Ink(ink);
    copy.shader = shader;
    copy.style = 0;
    copy.aa = false; // shared edges must not show seams
    draw(path, copy);
  }

  private void mesh(BufferedImage image, int cols, int rows, float[] v, int from, int[] colors, int colorFrom, Ink ink) {
    Ink k = new Ink(ink == null ? PLAIN : ink);
    k.shader = new Obj("Landroid/graphics/BitmapShader;");
    Shading.Image texture = new Shading.Image(image, "CLAMP", "CLAMP");
    texture.filter = k.flag(Ink.FILTER) != 0;
    k.shader.data = texture;
    float cw = image.getWidth() / (float) cols, ch = image.getHeight() / (float) rows;
    for (int y = 0; y < rows; y++) for (int x = 0; x < cols; x++) for (int half = 0; half < 2; half++) {
      int[] corner = half == 0 ? new int[]{0, 0, 0, 1, 1, 1} : new int[]{0, 0, 1, 1, 1, 0};
      float[] p = new float[6], uv = new float[6];
      int[] c = colors == null ? null : new int[3];
      for (int i = 0; i < 3; i++) {
        int gx = x + corner[2 * i], gy = y + corner[2 * i + 1], at = gy * (cols + 1) + gx;
        p[2 * i] = v[from + 2 * at];
        p[2 * i + 1] = v[from + 2 * at + 1];
        uv[2 * i] = gx * cw;
        uv[2 * i + 1] = gy * ch;
        if (c != null) c[i] = colors[colorFrom + at];
      }
      triangle(p, uv, c, k);
    }
  }

  // ---- text ----

  /** Glyphs in their own coordinates, placed on the canvas by a transform. */
  /** How much fake bold adds to a letter, to the right and up: less of it for larger text. */
  static float bolder(Ink ink) { return ink.textSize * (1 / 24f + (1 / 32f - 1 / 24f) * Math.max(0, Math.min(1, (ink.textSize - 9) / 27))); }

  private static Shape bold(Shape outline, Ink ink) {
    float extra = bolder(ink);
    Area both = new Area(new BasicStroke(extra).createStrokedShape(outline));
    both.add(new Area(outline));
    return AffineTransform.getTranslateInstance(extra / 2, -extra / 2).createTransformedShape(both);
  }

  void glyphs(java.awt.font.GlyphVector glyphs, AffineTransform place, Ink ink) {
    live();
    if (log != null) {
      Ink k = new Ink(ink);
      log.add(c -> c.glyphs(glyphs, place, k));
      return;
    }
    if (state.clip.isEmpty()) return;
    Mat t = total();
    Rectangle2D ink2d = glyphs.getVisualBounds();
    if (ink2d.isEmpty()) {
      // Whitespace, or a color emoji: those have pixels but no outline.
      Rectangle2D logical = glyphs.getLogicalBounds();
      logical.setRect(logical.getX(), logical.getY(), logical.getWidth(), logical.getHeight() + glyphs.getGlyphPosition(0).getY());
      if (!logical.isEmpty()) colored(glyphs, place, logical, t, ink);
      return;
    }
    Blend.Tone tone = Blend.tone(ink.colorFilter);
    if (!formatted() && ink.shader == null && ink.style == 0 && ink.mask == null && ink.shadowRadius == 0 && ink.pathEffect == null && !ink.fakeBold
        && ink.blend() == Blend.SRC_OVER && !t.perspective()) {
      Rectangle bounds = outset(t.map(place.createTransformedShape(ink2d)).getBounds2D());
      bounds.grow(2, 2);
      Rectangle visible = bounds.intersection(state.clip);
      if (visible.isEmpty()) return;
      if (state.soft == null || state.soft.surrounds(visible)) {
        int color = faded(tone == null ? ink.color : tone.color(ink.color));
        if (color >>> 24 == 0) return;
        AffineTransform all = new AffineTransform(t);
        all.concatenate(place);
        if (frame != null) {
          double x = Math.floor(all.getTranslateX()), y = Math.floor(all.getTranslateY());
          int argb = tone == null ? ink.color : tone.color(ink.color);
          if (plain(visible) && kept(visible, bounds.x, bounds.y, bounds.width, bounds.height,
              () -> new TextKey(glyphs, all.getScaleX(), all.getShearX(), all.getShearY(), all.getScaleY(),
                  Math.round((all.getTranslateX() - x) * 256), Math.round((all.getTranslateY() - y) * 256),
                  new Rectangle(bounds.x - (int) x, bounds.y - (int) y, bounds.width, bounds.height)),
              () -> letters(glyphs, all, bounds), null, null, argb, null, Blend.SRC_OVER)) return;
          int[] cover = letters(glyphs, all, visible);
          blend(visible, cover, null, null, argb, null, Blend.SRC_OVER);
          Scratch.give(cover);
          return;
        }
        g.setTransform(IDENTITY);
        g.setClip(state.clip);
        g.setComposite(AlphaComposite.SrcOver);
        g.setColor(new Color(color, true));
        antialias(g, true);
        g.setTransform(all);
        g.drawGlyphVector(glyphs, 0, 0);
        g.setTransform(IDENTITY);
        return;
      }
    }
    Shape outline = place.createTransformedShape(glyphs.getOutline());
    if (ink.fakeBold) {
      outline = bold(outline, ink);
    }
    Ink smooth = new Ink(ink);
    smooth.aa = true; // text is always antialiased
    draw(outline, smooth);
  }

  /** Coverage of text, by the same rasterizer that draws it in software. */
  private static int[] letters(java.awt.font.GlyphVector glyphs, AffineTransform all, Rectangle area) {
    int n = area.width * area.height;
    int[] mask = Scratch.take(n);
    Graphics2D g = graphics(Scratch.over(mask, area.width, area.height));
    g.translate(-area.x, -area.y);
    g.transform(all);
    g.setColor(Color.WHITE);
    g.drawGlyphVector(glyphs, 0, 0);
    g.dispose();
    for (int i = 0; i < n; i++) mask[i] >>>= 24;
    return mask;
  }

  /** Emoji keep their own colors. The paint supplies alpha, filter and blend mode. */
  private void colored(java.awt.font.GlyphVector glyphs, AffineTransform place, Rectangle2D logical, Mat t, Ink ink) {
    Rectangle area = outset(t.map(place.createTransformedShape(logical)).getBounds2D());
    area.grow(2, 2);
    area = area.intersection(state.clip);
    if (area.isEmpty()) return;
    BufferedImage image = buffer(area.width, area.height);
    Graphics2D p = graphics(image);
    p.translate(-area.x, -area.y);
    p.transform(t);
    p.transform(place);
    p.setColor(Color.BLACK);
    if (glyphs instanceof Emoji.Run pictures) pictures.draw(p);
    else p.drawGlyphVector(glyphs, 0, 0); // the emoji of this computer
    p.dispose();
    Shading.Image source = new Shading.Image(image, "DECAL", "DECAL");
    source.filter = false;
    composite(area, source, new Mat(AffineTransform.getTranslateInstance(area.x, area.y)), ink.color >>> 24,
        Blend.tone(ink.colorFilter), ink.blend(), false);
  }

  int density() { return density; }
  List<Consumer<GuestCanvas>> recorded() { return List.copyOf(log); }

  Rectangle deviceClip() { return state.clip; }

  /** Modulate each draw until restore. Record the factor so playback inherits the destination's alpha. */
  void fade(float by) {
    if (by == 1) return;
    if (log != null) log.add(c -> c.fade(by));
    alpha *= by;
  }

  // ---- render nodes ----

  void node(RenderNodes.Node node) {
    live();
    if (log != null) { log.add(c -> c.node(node)); return; }
    if (raised != null && node.z() > 0) {
      State at = state.copy();
      Origin from = origin;
      float faded = alpha;
      raised.add(() -> {
        State now = state;
        Origin before = origin;
        float then = alpha;
        state = at;
        origin = from;
        alpha = faded;
        try { node.draw(this, true); }
        finally { state = now; origin = before; alpha = then; }
      });
      heights.add(node.z());
      return;
    }
    node.draw(this, false);
  }

  private void enableZ() {
    live();
    if (log != null) { log.add(GuestCanvas::enableZ); return; }
    raised = new ArrayList<>();
    heights = new ArrayList<>();
  }

  private void disableZ() {
    if (log != null) { log.add(GuestCanvas::disableZ); return; }
    if (raised == null) return;
    List<Runnable> nodes = raised;
    List<Float> z = heights;
    raised = null;
    heights = null;
    java.util.stream.IntStream.range(0, nodes.size()).boxed().sorted((p, q) -> Float.compare(z.get(p), z.get(q)))
        .forEach(i -> nodes.get(i).run());
  }

  /** Ambient and key light shadows of an outline at height z, using the light every Android window has. */
  void shadow(Shape local, float z, int ambient, int spot, float opacity) {
    if (log != null) { Shape s = copy(local); log.add(c -> c.shadow(s, z, ambient, spot, opacity)); return; }
    if (z <= 0 || state.clip.isEmpty()) return;
    Mat t = total();
    // Android's light: above the middle of the top edge, 500 dp up and 800 dp wide. The spot shadow spreads and moves
    // with the caster's height, the ambient one only surrounds it.
    double lightZ = 1000, lightX = (target == null ? width : target.getWidth()) / 2d, ratio = Math.min(.95, z / Math.max(1, lightZ - z)), blur = 1600 * ratio;
    int near = Math.round(.039f * 255 * opacity * (ambient >>> 24) / 255f), far = Math.round(.19f * 255 * opacity * (spot >>> 24) / 255f);
    double[] box = Shadows.box(local, t);
    if (box != null) {
      double edge = z / 2;
      shadow(Shadows.grown(box, 1, 0, edge), edge * (1 + z / 128), 1 / (1 + z / 128), near << 24 | ambient & 0xffffff);
      shadow(Shadows.grown(box, 1 + ratio, -ratio * lightX, blur), 2 * blur, 1, far << 24 | spot & 0xffffff);
      return;
    }
    Shape device = t.map(local);
    mask(device, Math.max(1, z / 2 * .48f), "NORMAL", new Ink(near << 24 | ambient & 0xffffff), null, null);
    AffineTransform cast = new AffineTransform(1 + ratio, 0, 0, 1 + ratio, -ratio * lightX, 0);
    mask(cast.createTransformedShape(device), (float) Math.max(1, .396 * blur), "NORMAL", new Ink(Math.round(far * .83f) << 24 | spot & 0xffffff), null, null);
  }

  private void shadow(double[] box, double fade, double most, int color) {
    Rectangle area = new Rectangle((int) Math.floor(box[0]), (int) Math.floor(box[1]), 0, 0);
    area.add((int) Math.ceil(box[2]), (int) Math.ceil(box[3]));
    area = area.intersection(state.clip);
    if (area.isEmpty() || color >>> 24 == 0) return;
    if (frame != null && plain(area)) {
      double x = Math.floor(box[0]), y = Math.floor(box[1]);
      Rectangle all = new Rectangle((int) x, (int) y, 0, 0);
      all.add((int) Math.ceil(box[2]), (int) Math.ceil(box[3]));
      if (kept(area, all.x, all.y, all.width, all.height, () -> new ShadeKey(box[0] - x, box[1] - y, box[2] - x, box[3] - y, box[4], fade, most),
          () -> Shadows.mask(box, fade, most, all), null, null, color, null, Blend.SRC_OVER)) return;
    }
    int[] mask = Shadows.mask(box, fade, most, area);
    blend(area, mask, null, null, color, null, Blend.SRC_OVER);
    Scratch.give(mask);
  }

  // ---- android.graphics.Canvas ----

  static Object invoke(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>") || name.equals("setBitmap")) {
      if (method.equals("<init>()V")) construct(self, null);
      else if (method.equals("<init>(Landroid/graphics/Bitmap;)V") || name.equals("setBitmap")) construct(self, a[0]);
      else throw new UnsupportedOperationException(owner + "." + method);
      return null;
    }
    if (self == null) {
      if (name.equals("freeTextLayoutCaches")) return null; // no process-wide text cache to drop
      throw new UnsupportedOperationException(owner + "." + method);
    }
    return ((GuestCanvas) self.data).canvas(vm, name, method, a);
  }

  private static Mat mat(Object peer) { return peer == null ? null : (Mat) data(peer); }

  private static Rectangle2D rect(Object[] a, int i) {
    double l = f(a[i]), t = f(a[i + 1]);
    return new Rectangle2D.Double(l, t, f(a[i + 2]) - l, f(a[i + 3]) - t);
  }

  /** Android draws a rectangle with swapped edges as if they were sorted, except in rounded shapes. */
  private static Rectangle2D sorted(Rectangle2D r) {
    if (r.getWidth() >= 0 && r.getHeight() >= 0) return r;
    double x = Math.min(r.getX(), r.getX() + r.getWidth()), y = Math.min(r.getY(), r.getY() + r.getHeight());
    return new Rectangle2D.Double(x, y, Math.abs(r.getWidth()), Math.abs(r.getHeight()));
  }

  private Object canvas(Vm vm, String name, String method, Object[] a) {
    live();
    switch (name) {
      case "getWidth" -> { return width; }
      case "getHeight" -> { return height; }
      case "getDensity" -> { return density; }
      case "setDensity" -> density = (int) a[0];
      case "isOpaque" -> { return target != null && target.getType() == BufferedImage.TYPE_INT_RGB ? 1 : 0; }
      case "isHardwareAccelerated" -> { return peer.type.equals(RenderNodes.CANVAS) ? 1 : 0; }
      case "getMaximumBitmapWidth", "getMaximumBitmapHeight" -> { return 32766; }
      case "getDrawFilter" -> { return null; }
      case "save" -> { return save(); }
      case "restore" -> restore();
      case "getSaveCount" -> { return saved.size() + 1; }
      case "restoreToCount" -> {
        int count = (int) a[0];
        if (count < 1) throw new Vm.Thrown(new IllegalArgumentException("Underflow in restoreToCount - more restores than saves"));
        while (saved.size() >= count) restore();
      }
      case "saveLayer", "saveLayerAlpha" -> {
        boolean floats = method.startsWith("(FFFF", name.length());
        Rectangle2D bounds = floats ? rect(a, 0) : a[0] == null ? null : Geometry.bounds((Obj) a[0]);
        Object last = a[floats ? 4 : 1];
        Ink ink = null;
        if (name.equals("saveLayerAlpha")) ink = new Ink(Math.min(255, Math.max(0, (int) last)) << 24);
        else if (last != null) ink = ink(last);
        return saveLayer(bounds, ink, null);
      }
      case "translate" -> concat(AffineTransform.getTranslateInstance(f(a[0]), f(a[1])));
      case "scale" -> {
        if (a.length == 2) concat(AffineTransform.getScaleInstance(f(a[0]), f(a[1])));
        else {
          Mat m = new Mat();
          m.translate(f(a[2]), f(a[3]));
          m.scale(f(a[0]), f(a[1]));
          m.translate(-f(a[2]), -f(a[3]));
          concat(m);
        }
      }
      case "rotate" -> {
        Mat m = new Mat();
        if (a.length == 3) m.translate(f(a[1]), f(a[2]));
        m.concatenate(Mat.rotation(f(a[0])));
        if (a.length == 3) m.translate(-f(a[1]), -f(a[2]));
        concat(m);
      }
      case "skew" -> concat(AffineTransform.getShearInstance(f(a[0]), f(a[1])));
      case "concat" -> { if (a[0] != null) concat(mat(a[0])); }
      case "setMatrix" -> setMatrix(mat(a[0]));
      case "getMatrix" -> {
        if (a.length == 1) { (mat(a[0])).setTransform(state.matrix); return null; }
        Obj m = vm.allocate(Mat.TYPE);
        m.data = new Mat(state.matrix);
        return m;
      }
      case "clipRect", "clipOutRect", "clipPath", "clipOutPath" -> {
        String op = name.startsWith("clipOut") ? "DIFFERENCE" : "INTERSECT";
        if (a[a.length - 1] instanceof Obj o && o.type.equals("Landroid/graphics/Region$Op;")) op = (String) o.data;
        Shape shape;
        if (name.endsWith("Path")) shape = (Shape) data(a[0]);
        else if (a[0] instanceof Obj r) shape = Geometry.bounds(r);
        else if (method.startsWith("(I", name.length()))
          shape = new Rectangle((int) a[0], (int) a[1], (int) a[2] - (int) a[0], (int) a[3] - (int) a[1]);
        else shape = rect(a, 0);
        return clip(shape, op) ? 1 : 0;
      }
      case "getClipBounds" -> {
        Rectangle r = clipBounds();
        Obj out = a.length == 0 ? vm.allocate(Geometry.RECT) : (Obj) a[0];
        Geometry.set(out, r.x, r.y, r.x + r.width, r.y + r.height);
        return a.length == 0 ? out : r.isEmpty() ? 0 : 1;
      }
      case "quickReject" -> {
        Rectangle2D r = a[0] instanceof Obj o ? o.data instanceof Shape s ? s.getBounds2D() : Geometry.bounds(o) : rect(a, 0);
        return rejects(r) ? 1 : 0;
      }
      case "drawColor", "drawARGB", "drawRGB", "drawPaint" -> {
        Ink ink;
        if (name.equals("drawPaint")) ink = ink(a[0]);
        else {
          int argb = name.equals("drawColor") ? a[0] instanceof Long l ? Tones.argb(l) : (int) a[0]
              : name.equals("drawRGB") ? 0xff000000 | (int) a[0] << 16 | (int) a[1] << 8 | (int) a[2]
              : (int) a[0] << 24 | (int) a[1] << 16 | (int) a[2] << 8 | (int) a[3];
          ink = new Ink(argb);
          if (a[0] instanceof Long l) ink.wide = l;
          if (name.equals("drawColor") && a.length == 2) ink.xfer = xfer(Blend.of(a[1]));
        }
        cover(ink);
      }
      case "drawRect" -> draw(sorted(a[0] instanceof Obj r ? Geometry.bounds(r) : rect(a, 0)), ink(a[a.length - 1]));
      case "drawOval" -> {
        Rectangle2D r = a[0] instanceof Obj o ? Geometry.bounds(o) : rect(a, 0);
        draw(new Ellipse2D.Double(r.getX(), r.getY(), r.getWidth(), r.getHeight()), ink(a[a.length - 1]));
      }
      case "drawCircle" -> {
        float r = f(a[2]);
        if (r > 0) draw(new Ellipse2D.Double(f(a[0]) - r, f(a[1]) - r, 2 * r, 2 * r), ink(a[3]));
      }
      case "drawRoundRect" -> {
        boolean object = a[0] instanceof Obj;
        Rectangle2D r = object ? Geometry.bounds((Obj) a[0]) : rect(a, 0);
        float rx = f(a[object ? 1 : 4]), ry = f(a[object ? 2 : 5]);
        draw(Paths.rounded(r, rx, ry), ink(a[a.length - 1]));
      }
      case "drawDoubleRoundRect" -> {
        Path2D ring = new Path2D.Double(Path2D.WIND_EVEN_ODD);
        boolean arrays = a[1] instanceof float[];
        ring.append(arrays ? Paths.rounded(Geometry.bounds((Obj) a[0]), (float[]) a[1], true)
            : Paths.rounded(Geometry.bounds((Obj) a[0]), f(a[1]), f(a[2])), false);
        ring.append(arrays ? Paths.rounded(Geometry.bounds((Obj) a[2]), (float[]) a[3], true)
            : Paths.rounded(Geometry.bounds((Obj) a[3]), f(a[4]), f(a[5])), false);
        draw(ring, ink(a[a.length - 1]));
      }
      case "drawArc" -> {
        boolean object = a[0] instanceof Obj;
        Rectangle2D r = object ? Geometry.bounds((Obj) a[0]) : rect(a, 0);
        int i = object ? 1 : 4;
        float start = f(a[i]), sweep = f(a[i + 1]);
        boolean center = (int) a[i + 2] != 0;
        if (Math.abs(sweep) >= 360) draw(new Ellipse2D.Double(r.getX(), r.getY(), r.getWidth(), r.getHeight()), ink(a[a.length - 1]));
        else draw(new Arc2D.Double(r, -start, -sweep, center ? Arc2D.PIE : Arc2D.OPEN), ink(a[a.length - 1]));
      }
      case "drawPath" -> draw((Shape) data(a[0]), ink(a[1]));
      case "drawRegion" -> {
        Ink k = new Ink(ink(a[1]));
        k.aa = false;
        draw((Shape) data(a[0]), k);
      }
      case "drawLine" -> line(new float[]{f(a[0]), f(a[1]), f(a[2]), f(a[3])}, 0, 4, ink(a[4]));
      case "drawLines" -> {
        float[] p = (float[]) a[0];
        if (a.length == 2) line(p, 0, p.length, ink(a[1]));
        else line(p, (int) a[1], (int) a[2], ink(a[3]));
      }
      case "drawPoint" -> points(new float[]{f(a[0]), f(a[1])}, 0, 2, ink(a[2]));
      case "drawPoints" -> {
        float[] p = (float[]) a[0];
        if (a.length == 2) points(p, 0, p.length, ink(a[1]));
        else points(p, (int) a[1], (int) a[2], ink(a[3]));
      }
      case "drawBitmap" -> bitmap(a, method);
      case "drawBitmapMesh" -> mesh(Bitmaps.image(a[0]), (int) a[1], (int) a[2], (float[]) a[3], (int) a[4], (int[]) a[5], (int) a[6],
          a[7] == null ? null : ink(a[7]));
      case "drawVertices" -> triangles(Gfx.ordinal(a[0]), (float[]) a[2], (int) a[3], (int) a[1], (float[]) a[4], (int) a[5],
          (int[]) a[6], (int) a[7], (short[]) a[8], (int) a[9], (int) a[10], ink(a[11]));
      case "drawPatch" -> Bitmaps.patch(this, (Obj) a[0], Geometry.bounds((Obj) a[1]), a[2] == null ? null : ink(a[2]));
      case "drawPicture" -> RenderNodes.picture(this, (Obj) a[0], a.length > 1 ? Geometry.bounds((Obj) a[1]) : null);
      case "drawRenderNode" -> node((RenderNodes.Node) data(a[0]));
      case "enableZ" -> enableZ();
      case "disableZ" -> disableZ();
      default -> {
        return PaintText.draw(this, method, a);
      }
    }
    return null;
  }

  static Obj xfer(Blend mode) {
    Obj o = new Obj("Landroid/graphics/PorterDuffXfermode;");
    o.data = mode;
    return o;
  }

  /** Fill the clip, for drawColor and drawPaint. */
  void cover(Ink ink) {
    if (log != null) { Ink k = new Ink(ink); log.add(c -> c.cover(k)); return; }
    if (state.clip.isEmpty()) return;
    Shading shading = Shading.of(ink.shader);
    if (shading == null) {
      Ink k = new Ink(ink);
      k.style = 0;
      solid(new Rectangle(state.clip), k, Blend.tone(ink.colorFilter));
    } else composite(new Rectangle(state.clip), shading, total(), ink.color >>> 24, Blend.tone(ink.colorFilter), ink.blend(), false);
  }

  private void line(float[] p, int from, int count, Ink ink) {
    Ink k = new Ink(ink);
    k.style = 1;
    for (int i = from; i + 3 < from + count; i += 4) {
      if (p[i] == p[i + 2] && p[i + 1] == p[i + 3]) { points(p, i, 2, ink); continue; }
      draw(new java.awt.geom.Line2D.Float(p[i], p[i + 1], p[i + 2], p[i + 3]), k);
    }
  }

  private void points(float[] p, int from, int count, Ink ink) {
    Ink k = new Ink(ink);
    k.style = 0;
    float w = ink.width > 0 ? ink.width : (float) (1 / Math.max(1e-6, Math.sqrt(Math.abs(total().getDeterminant()))));
    for (int i = from; i + 1 < from + count; i += 2) {
      double x = p[i] - w / 2d, y = p[i + 1] - w / 2d;
      draw(ink.cap == BasicStroke.CAP_ROUND ? new Ellipse2D.Double(x, y, w, w) : new Rectangle2D.Double(x, y, w, w), k);
    }
  }

  private void bitmap(Object[] a, String method) {
    if (a[0] instanceof int[] colors) {
      // Deprecated pixel array form: colors, offset, stride, x, y, width, height, hasAlpha, paint
      boolean floats = method.startsWith("drawBitmap([IIIFF");
      int w = (int) a[5], h = (int) a[6];
      BufferedImage image = buffer(w, h);
      int[] out = Bitmaps.pixels(image);
      for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int c = colors[(int) a[1] + y * (int) a[2] + x];
        out[y * w + x] = Blend.premultiply((int) a[7] != 0 ? c : c | 0xff000000);
      }
      double x = floats ? f(a[3]) : (int) a[3], y = floats ? f(a[4]) : (int) a[4];
      image(image, new Rectangle(0, 0, w, h), new Rectangle2D.Double(x, y, w, h), a[8] == null ? null : ink(a[8]));
      return;
    }
    BufferedImage image = Bitmaps.image(a[0]);
    Ink ink = a[a.length - 1] == null ? null : ink(a[a.length - 1]);
    Rectangle whole = new Rectangle(0, 0, image.getWidth(), image.getHeight());
    if (method.startsWith("drawBitmap(Landroid/graphics/Bitmap;FF")) {
      // A bitmap of another density draws at its scaled size unless either density is unknown.
      int from = Bitmaps.density(image);
      double scale = density == 0 || from == 0 || from == density ? 1 : (double) density / from;
      image(image, whole, new Rectangle2D.Double(f(a[1]), f(a[2]), image.getWidth() * scale, image.getHeight() * scale), ink);
    } else if (a[1] instanceof Obj m && m.data instanceof Mat t) image(image, t, ink);
    else {
      Rectangle2D src = a[1] == null ? whole : Geometry.bounds((Obj) a[1]);
      if (a[2] == null) throw new Vm.Thrown(new NullPointerException());
      image(image, src, Geometry.bounds((Obj) a[2]), ink);
    }
  }
}
