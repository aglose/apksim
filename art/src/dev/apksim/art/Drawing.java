package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.Shape;
import java.awt.geom.AffineTransform;

/** Painting of views in their parent, and calls into guest drawables. */
final class Drawing {
  private static final String RECT = "(Landroid/graphics/Rect;)Z";
  private Drawing() {}

  static int minimum(Vm vm, Obj d, boolean width) { return (int) vm.call(d, width ? "getMinimumWidth" : "getMinimumHeight", "()I"); }
  static int intrinsic(Vm vm, Obj d, boolean width) { return (int) vm.call(d, width ? "getIntrinsicWidth" : "getIntrinsicHeight", "()I"); }

  static boolean state(Vm vm, Obj d, int[] state) {
    return (int) vm.call(d, "isStateful", "()Z") != 0 && (int) vm.call(d, "setState", "([I)Z", (Object) state) != 0;
  }
  static boolean visible(Vm vm, Obj d) { return (int) vm.call(d, "isVisible", "()Z") != 0; }
  static void bounds(Vm vm, Obj d, int l, int t, int r, int b) { vm.call(d, "setBounds", "(IIII)V", l, t, r, b); }
  static int[] padding(Vm vm, Obj d) {
    Obj rect = vm.construct(Rects.TYPE);
    return (int) vm.call(d, "getPadding", RECT, rect) != 0 ? Rects.get(rect) : null;
  }

  static void draw(Vm vm, Obj d, GuestCanvas c) {
    if (c.dry && d.type.startsWith("Landroid/")) {
      // The traversal skips rasterization, but a running vector normally asks
      // for its next frame in draw(). A headless spinner needs that tick too.
      Obj current = d.data instanceof ContainerDrawables group ? group.current : d;
      if (current != null && current.data instanceof VectorDrawables.Animated vector && vector.running()) vector.animate();
      c.liveContent();
      if (c.recordingView()) MovieFrames.drawable(d, c);
      return;
    }
    vm.call(d, "draw", Widget.CANVAS, c.peer);
  }

  /** Run with the canvas moved by a scroll offset. */
  static void at(GuestCanvas c, double x, double y, Runnable run) {
    if (x == 0 && y == 0) { run.run(); return; }
    int count = c.save();
    c.concat(AffineTransform.getTranslateInstance(x, y));
    try { run.run(); } finally { while (c.saveCount() > count) c.restore(); }
  }

  /** Consume the current frame's request before computeScroll. A scroller (for example
   * NumberPicker's wheel) can invalidate itself there to request the next frame. */
  private static boolean beginDraw(Widget w) {
    boolean draw = w.drawDirty;
    w.drawDirty = w.childDirty = false;
    w.vComputeScroll();
    // Query guest overrides during traversal, never from PixelCopy or movie playback.
    if (draw || w.drawDirty) w.overlapping = w.getHasOverlappingRendering();
    return draw || w.drawDirty;
  }

  /** Run the drawing callbacks of views that asked for it, without rasterizing. */
  static void refresh(Widget w, MovieFrames movie) {
    if (w.visibility != 0 || w.width == 0 || w.height == 0) return;
    if (!w.drawDirty && !w.childDirty) return;
    if (beginDraw(w)) {
      try (GuestCanvas c = GuestCanvas.traversal(w.width, w.height, movie)) {
        if ((w.scrollX | w.scrollY) != 0) c.concat(AffineTransform.getTranslateInstance(-w.scrollX, -w.scrollY));
        c.render(w, null);
      }
      return;
    }
    for (View c : java.util.List.copyOf(w.children)) if (c instanceof Widget k && (k.drawDirty || k.childDirty)) refresh(k, movie);
  }

  /** Paint a child with its transform, alpha, shadow and clip. The canvas is in its parent's coordinates. */
  static boolean child(Widget w, GuestCanvas c) {
    MovieFrames.Picture parent = c.beginChild(w);
    try { return drawChild(w, c); }
    finally { c.endChild(parent); }
  }

  private static boolean drawChild(Widget w, GuestCanvas c) {
    Vm vm = w.vm;
    boolean dry = c.dry;
    if (dry && !w.drawDirty && !w.childDirty && w.animation == null) return false; // a hidden one still ends its animation
    // Reading window pixels or explicitly drawing into a bitmap must not consume
    // a pending invalidation before traversal records the new content.
    if (dry) beginDraw(w);
    else w.vComputeScroll();
    boolean more = false;
    Animations.Transform moving = null;
    if (w.animation != null) {
      moving = new Animations.Transform();
      Animations.View run = w.animation;
      more = run.step(vm.framework.now(), moving, w.width, w.height, w.parent == null ? 0 : w.parent.width, w.parent == null ? 0 : w.parent.height);
      if (!more && run.ended && !run.fillAfter && w.animation == run) { // over: a view hidden meanwhile is gone from this frame on
        run.detach();
        w.animation = null;
        moving = null;
      }
    }
    if (w.visibility != 0 && moving == null && !w.fading || w.width <= 0 || w.height <= 0) {
      if (dry) w.drawDirty = w.childDirty = false;
      return more;
    }
    if (dry) c.nested(w, moving);
    else if (paint(w, c, moving, null) && more) vm.framework.invalidate();
    return more;
  }

  /** Playback never computes a scroll, advances an animation or asks a guest for an outline. */
  static void replay(Widget w, GuestCanvas c, MovieFrames movie) {
    MovieFrames.Picture picture = movie.get(w);
    if (picture == null || w.visibility != 0 && picture.moving == null && !w.fading || w.width <= 0 || w.height <= 0) return;
    paint(w, c, picture.moving, picture);
  }

  private static boolean paint(Widget w, GuestCanvas c, Animations.Transform moving, MovieFrames.Picture replay) {
    Vm vm = w.vm;
    float alpha = Math.max(0, Math.min(1, w.alphaF * w.transitionAlpha * (moving == null ? 1 : moving.alpha)));
    if (alpha <= 0) return false;
    int count = c.save();
    try {
      AffineTransform place = AffineTransform.getTranslateInstance(w.l, w.t);
      if (moving != null) place.concatenate(moving.matrix);
      if (w.moved()) place.concatenate(w.matrix());
      c.concat(place);
      Rectangle bounds = new Rectangle(0, 0, w.width, w.height);
      boolean clip = !(w.parent instanceof Group p) || p.clipChildren;
      if (clip && c.rejects(bounds) && w.getZ() == 0) return false;
      Shape outline = null;
      float solid = 1;
      if (replay == null && w.outlineProvider != null && (w.clipOutline || w.getZ() > 0)) {
        Obj edge = vm.construct(Paths.OUTLINE);
        vm.call(w.outlineProvider, "getOutline", "(Landroid/view/View;" + Paths.OUTLINE + ")V", w.peer, edge);
        outline = edge.data instanceof Shape s ? s : null;
        solid = Gfx.f(vm.call(edge, "getAlpha", "()F"));
      }
      if (w.getZ() > 0 && outline != null && solid > 0 && w.reveal == null) c.shadow(outline, w.getZ(), w.ambientShadow, w.spotShadow, alpha * solid);
      if (clip) c.clip(bounds, "INTERSECT");
      if (w.clipBounds != null) {
        int[] r = Rects.get(w.clipBounds);
        c.clip(new Rectangle(r[0], r[1], r[2] - r[0], r[3] - r[1]), "INTERSECT");
      }
      if (w.reveal != null) c.clip(w.reveal, "INTERSECT");
      if (w.clipOutline && outline != null) c.clip(outline, "INTERSECT");
      // A view with a layer paints into an image of its own size, so a blend mode it paints with sees only its own pixels.
      if (w.renderEffect != null || w.layerType != 0 || alpha < 1 && w.overlapping) {
        GuestCanvas.Ink ink = w.layerPaint == null ? new GuestCanvas.Ink() : new GuestCanvas.Ink(GuestCanvas.ink(w.layerPaint));
        ink.color = Math.round((w.layerPaint == null ? 255 : ink.color >>> 24) * alpha) << 24;
        c.saveLayer(clip || w.layerType != 0 ? bounds : null, ink, w.renderEffect == null ? null : Effects.effect(w.renderEffect));
      } else c.fade(alpha);
      if ((w.scrollX | w.scrollY) != 0) c.concat(AffineTransform.getTranslateInstance(-w.scrollX, -w.scrollY));
      if (replay != null) replay.play(c);
      else c.nested(w, moving);
    } finally { while (c.saveCount() > count) c.restore(); }
    return true;
  }

  private static int scale(int argb, float by) { return Math.round((argb >>> 24) * by) << 24 | argb & 0xffffff; }

  /** Overlay scroll bars, shown while scrolling or always when fading is off. */
  static void scrollBars(Widget w, GuestCanvas c) {
    if (c.dry) return;
    long now = w.vm.framework.now();
    float alpha = !w.fadeBars ? 1 : w.barsUntil <= now ? 0 : Math.min(1, (w.barsUntil - now) / (float) Math.max(1, w.fadeDuration));
    if (alpha <= 0) return;
    int size = Math.max(4, w.scrollBarSize);
    if (w.verticalBar && !w.barHidden()) {
      int extent = w.extent("computeVerticalScrollExtent"), range = w.extent("computeVerticalScrollRange"), offset = w.extent("computeVerticalScrollOffset");
      if (extent > 0 && range > extent) {
        int length = Math.max(size * 2, Math.round((float) w.height * extent / range));
        int at = Math.round((float) (w.height - length) * offset / (range - extent));
        int x = w.barLeft(w.rtl()) ? 0 : w.width - size;
        thumb(w, c, w.barTrackV, w.scrollX + x, w.scrollY, size, w.height, alpha, true);
        thumb(w, c, w.barThumbV, w.scrollX + x, w.scrollY + at, size, length, alpha, false);
      } else if (w.trackAlwaysV) thumb(w, c, w.barTrackV, w.scrollX + (w.barLeft(w.rtl()) ? 0 : w.width - size), w.scrollY, size, w.height, alpha, true);
    }
    if (w.horizontalBar) {
      int extent = w.extent("computeHorizontalScrollExtent"), range = w.extent("computeHorizontalScrollRange"), offset = w.extent("computeHorizontalScrollOffset");
      if (extent > 0 && range > extent) {
        int length = Math.max(size * 2, Math.round((float) w.width * extent / range));
        int at = Math.round((float) (w.width - length) * offset / (range - extent));
        thumb(w, c, w.barTrackH, w.scrollX, w.scrollY + w.height - size, w.width, size, alpha, true);
        thumb(w, c, w.barThumbH, w.scrollX + at, w.scrollY + w.height - size, length, size, alpha, false);
      } else if (w.trackAlwaysH) thumb(w, c, w.barTrackH, w.scrollX, w.scrollY + w.height - size, w.width, size, alpha, true);
    }
  }
  private static void thumb(Widget w, GuestCanvas c, Object custom, int x, int y, int width, int height, float alpha, boolean track) {
    if (track && custom == null) return;
    if (custom instanceof Obj d) {
      w.vm.call(d, "setAlpha", "(I)V", Math.round(alpha * 255));
      bounds(w.vm, d, x, y, x + width, y + height);
      draw(w.vm, d, c);
      return;
    }
    c.draw(new Rectangle(x, y, width, height), new GuestCanvas.Ink(scale(0x80808080, alpha)));
  }
}
