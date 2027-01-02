package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.geom.Rectangle2D;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.util.ArrayList;
import java.util.List;

/** android.widget.Magnifier: a small window that shows part of a view enlarged. It is painted from the frame below it, so it is always up to date. */
final class Magnifiers implements Hosts.Peer {
  static final String TYPE = "Landroid/widget/Magnifier;", BUILDER = "Landroid/widget/Magnifier$Builder;";
  private static final String POINT = "Landroid/graphics/Point;", ILLEGAL = "should be ";
  static {
    Hosts.host(TYPE, Magnifiers.class);
    Hosts.host(BUILDER, Builder.class);
  }
  static void hosts() {}

  static final class Builder implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Widget view;
    private int width = 200, height = 96, dx, dy = -84, left = 1, top = 1, right = 1, bottom = 1;
    private float zoom = 1.25f, elevation = 8, corner = 4;
    private boolean clipping = true;
    private Obj overlay;
    Builder(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; overlay = vm.construct("Landroid/graphics/drawable/ColorDrawable;"); vm.call(overlay, "setColor", "(I)V", 0); }
    @Override public Obj peer() { return peer; }
    private static void positive(boolean ok, String what) { if (!ok) throw new Vm.Thrown(new IllegalArgumentException(what + " " + ILLEGAL + "positive")); }
    private static void natural(boolean ok, String what) { if (!ok) throw new Vm.Thrown(new IllegalArgumentException(what + " " + ILLEGAL + "non-negative")); }
    void init(View v) {
      if (v == null) throw new Vm.Thrown(new NullPointerException());
      view = (Widget) v;
    }
    Builder setSize(int w, int h) { positive(w > 0, "Width"); positive(h > 0, "Height"); width = w; height = h; return this; }
    Builder setInitialZoom(float v) { positive(v > 0, "Zoom"); zoom = v; return this; }
    Builder setElevation(float v) { natural(v >= 0, "Elevation"); elevation = v; return this; }
    Builder setCornerRadius(float v) { natural(v >= 0, "Corner radius"); corner = v; return this; }
    Builder setOverlay(Obj d) { overlay = d; return this; }
    Builder setDefaultSourceToMagnifierOffset(int x, int y) { dx = x; dy = y; return this; }
    Builder setClippingEnabled(boolean v) { clipping = v; return this; }
    Builder setSourceBounds(int l, int t, int r, int b) { left = l; top = t; right = r; bottom = b; return this; }
    Obj build() {
      Obj out = vm.allocate(TYPE);
      Magnifiers m = new Magnifiers(vm, out);
      out.data = m;
      m.b = this;
      m.zoom = zoom;
      return out;
    }
  }

  private final Vm vm;
  private Builder b;
  private float zoom;
  private boolean shown;
  private Win win;
  private float centerX, centerY; // of the source, in the window
  private int x, y, sourceX, sourceY; // corners, in the window
  Magnifiers(Vm vm, Obj peer) { this.vm = vm; }
  void init(View v) {
    b = new Builder(vm, null);
    b.init(v);
    zoom = b.zoom;
  }

  void show(float x, float y) { show(x, y, x + b.dx, y + b.dy); }
  void show(float sx, float sy, float mx, float my) {
    Widget v = b.view;
    win = v.attachedWin();
    if (win == null) return;
    int[] at = new int[2];
    v.getLocationInWindow(at);
    Rectangle seen = visible(v, at);
    sx = Math.max(0, Math.min(v.width, sx));
    sy = Math.max(0, Math.min(v.height, sy));
    centerX = at[0] + sx;
    centerY = at[1] + sy;
    int w = getSourceWidth(), h = getSourceHeight();
    sourceX = within(Math.round(centerX - w / 2f), w, b.left == 1 ? seen.x : 0, b.right == 1 ? seen.x + seen.width : win.width);
    sourceY = within(Math.round(centerY - h / 2f), h, b.top == 1 ? seen.y : 0, b.bottom == 1 ? seen.y + seen.height : win.height);
    x = Math.round(at[0] + mx - b.width / 2f);
    y = Math.round(at[1] + my - b.height / 2f);
    if (b.clipping) {
      x = Math.max(0, Math.min(win.width - b.width, x));
      y = Math.max(Insets.STATUS, Math.min(win.height - b.height, y));
    }
    if (!shown) { shown = true; vm.framework.windows.magnifiers.add(this); }
    vm.framework.invalidate();
  }
  private static int within(int at, int size, int from, int to) { return Math.max(from, Math.min(Math.max(from, to - size), at)); }
  /** What the parents of a view leave of it, in its window. */
  static Rectangle visible(Widget v, int[] at) {
    Rectangle r = new Rectangle(at[0], at[1], v.width, v.height);
    int[] p = new int[2];
    for (View up = v.parent; up instanceof Widget w; up = up.parent) {
      w.getLocationInWindow(p);
      r = r.intersection(new Rectangle(p[0], p[1], w.width, w.height));
    }
    return r;
  }
  void dismiss() { if (shown) { shown = false; vm.framework.windows.magnifiers.remove(this); vm.framework.invalidate(); } }
  void update() { if (shown) vm.framework.invalidate(); }
  void setZoom(float v) { Builder.positive(v > 0, "Zoom"); zoom = v; if (shown) { sourceX = Math.round(centerX - getSourceWidth() / 2f); sourceY = Math.round(centerY - getSourceHeight() / 2f); vm.framework.invalidate(); } }
  float getZoom() { return zoom; }
  int getWidth() { return b.width; }
  int getHeight() { return b.height; }
  int getSourceWidth() { return Math.round(b.width / zoom); }
  int getSourceHeight() { return Math.round(b.height / zoom); }
  float getElevation() { return b.elevation; }
  float getCornerRadius() { return b.corner; }
  int getDefaultHorizontalSourceToMagnifierOffset() { return b.dx; }
  int getDefaultVerticalSourceToMagnifierOffset() { return b.dy; }
  Obj getOverlay() { return b.overlay; }
  boolean isClippingEnabled() { return b.clipping; }
  private Obj point(int px, int py) {
    if (!shown) return null;
    Obj p = vm.construct(POINT);
    vm.call(p, "set", "(II)V", px, py);
    return p;
  }
  Obj getPosition() { return point(x + (win == null ? 0 : win.x), y + (win == null ? 0 : win.y)); }
  Obj getSourcePosition() { return point(sourceX + (win == null ? 0 : win.x), sourceY + (win == null ? 0 : win.y)); }

  static void draw(List<Magnifiers> all, BufferedImage frame, GuestCanvas c) {
    for (Magnifiers m : new ArrayList<>(all)) m.draw(frame, c);
  }
  private void draw(BufferedImage frame, GuestCanvas c) {
    if (win.removed || !win.visible || b.view.attachedWin() != win) return;
    Rectangle source = new Rectangle(sourceX + win.x, sourceY + win.y, getSourceWidth(), getSourceHeight());
    BufferedImage part = GuestCanvas.buffer(source.width, source.height);
    var g = part.createGraphics();
    try { g.drawImage(frame, -source.x, -source.y, null); } finally { g.dispose(); }
    int count = c.save();
    try {
      c.concat(java.awt.geom.AffineTransform.getTranslateInstance(x + win.x, y + win.y));
      RoundRectangle2D edge = new RoundRectangle2D.Float(0, 0, b.width, b.height, 2 * b.corner, 2 * b.corner);
      if (b.elevation > 0) c.shadow(edge, b.elevation, 0xff000000, 0xff000000, 1);
      c.clip(edge, "INTERSECT");
      GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000);
      c.image(part, new Rectangle(0, 0, source.width, source.height), new Rectangle2D.Float(0, 0, b.width, b.height), ink);
      if (b.overlay != null) {
        Drawing.bounds(vm, b.overlay, 0, 0, b.width, b.height);
        Drawing.draw(vm, b.overlay, c);
      }
    } finally { while (c.saveCount() > count) c.restore(); }
  }
}
