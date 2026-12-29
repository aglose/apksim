package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.Shape;
import java.awt.geom.AffineTransform;
import java.awt.geom.Rectangle2D;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;

/** RenderNode, RecordingCanvas and Picture: recorded drawing with properties applied at playback. */
final class RenderNodes {
  static final String NODE = "Landroid/graphics/RenderNode;";
  static final String CANVAS = "Landroid/graphics/RecordingCanvas;";
  static final String PICTURE = "Landroid/graphics/Picture;";

  static final class Node {
    private List<Consumer<GuestCanvas>> ops;
    private GuestCanvas recording;
    private int left, top, right, bottom, ambient = 0xff000000, spot = 0xff000000;
    private float x, y, z, elevation, rotation, rotationX, rotationY, scaleX = 1, scaleY = 1, alpha = 1;
    private float pivotX = Float.NaN, pivotY = Float.NaN, camera = -8;
    private Shape outline, clip;
    private float outlineAlpha = 1;
    private boolean clipToOutline, clipToBounds = true, overlapping, layer, forceDark = true;
    private Obj effectPeer, layerPaint, animation;
    private boolean drawing;

    float z() { return elevation + z; }

    Mat matrix() {
      Mat m = new Mat();
      double px = Float.isNaN(pivotX) ? (right - left) / 2d : pivotX, py = Float.isNaN(pivotY) ? (bottom - top) / 2d : pivotY;
      if (animation != null) m.pre((Mat) animation.data);
      m.translate(x, y);
      if (rotation == 0 && rotationX == 0 && rotationY == 0 && scaleX == 1 && scaleY == 1) return m;
      m.translate(px, py);
      if (rotationX != 0 || rotationY != 0) m.pre(tilt(rotationX, rotationY, rotation, Math.abs(camera)));
      else if (rotation != 0) m.concatenate(Mat.rotation(rotation));
      m.scale(scaleX, scaleY);
      m.translate(-px, -py);
      return m;
    }

    void draw(GuestCanvas c, boolean raised) {
      if (ops == null || alpha <= 0) return;
      if (drawing) throw new IllegalStateException("render node draws itself");
      drawing = true;
      int count = c.save();
      float before = c.fade(1);
      try {
        c.concat(AffineTransform.getTranslateInstance(left, top));
        Mat m = matrix();
        if (!m.isIdentity()) c.concat(m);
        if (raised && outline != null) c.shadow(outline, z(), ambient, spot, outlineAlpha * alpha);
        int w = right - left, h = bottom - top;
        Rectangle2D area = new Rectangle2D.Double(0, 0, w, h);
        Effects.Effect effect = Effects.effect(effectPeer);
        // An alpha over content that may overlap needs a layer to fade as one image.
        boolean group = effect != null || layer || alpha < 1 && overlapping;
        if (group) {
          GuestCanvas.Ink ink = layer && layerPaint != null ? new GuestCanvas.Ink(GuestCanvas.ink(layerPaint)) : new GuestCanvas.Ink();
          ink.color = Math.round((ink.color >>> 24) * alpha) << 24;
          if (clipToBounds) c.clip(area, "INTERSECT"); // also what an effect spreads outside
          c.saveLayer(effect == null && clipToBounds ? area : null, ink, effect);
        } else c.fade(alpha);
        if (clipToBounds) c.clip(area, "INTERSECT");
        if (clip != null) c.clip(clip, "INTERSECT");
        if (clipToOutline && outline != null) c.clip(outline, "INTERSECT");
        c.play(ops);
      } finally {
        while (c.saveCount() > count) c.restore();
        c.unfade(before);
        drawing = false;
      }
    }
  }

  /** View and RenderNode 3D rotation: about X, then Y, then Z, seen from cameraDistance * 72 pixels. */
  static Mat tilt(double rx, double ry, double rz, double distance) {
    double sx = Math.sin(Math.toRadians(rx)), cx = Math.cos(Math.toRadians(rx));
    double sy = Math.sin(Math.toRadians(ry)), cy = Math.cos(Math.toRadians(ry));
    double sz = Math.sin(Math.toRadians(rz)), cz = Math.cos(Math.toRadians(rz));
    // Screen coordinates: x right, y down, z away from the viewer.
    double[] z = {cz, -sz, 0, sz, cz, 0, 0, 0, 1};
    double[] y = {cy, 0, sy, 0, 1, 0, -sy, 0, cy};
    double[] x = {1, 0, 0, 0, cx, sx, 0, -sx, cx};
    double[] r = Mat.times(Mat.times(x, y), z);
    double d = Math.max(1, distance * 72);
    return new Mat().all(r[0], r[1], 0, r[3], r[4], 0, r[6] / d, r[7] / d, 1);
  }

  private static Object set(Node n, String key, float value) {
    float old;
    switch (key) {
      case "TranslationX" -> { old = n.x; n.x = value; }
      case "TranslationY" -> { old = n.y; n.y = value; }
      case "TranslationZ" -> { old = n.z; n.z = value; }
      case "Elevation" -> { old = n.elevation; n.elevation = value; }
      case "RotationX" -> { old = n.rotationX; n.rotationX = value; }
      case "RotationY" -> { old = n.rotationY; n.rotationY = value; }
      case "RotationZ" -> { old = n.rotation; n.rotation = value; }
      case "ScaleX" -> { old = n.scaleX; n.scaleX = value; }
      case "ScaleY" -> { old = n.scaleY; n.scaleY = value; }
      case "PivotX" -> { old = n.pivotX; n.pivotX = value; }
      case "PivotY" -> { old = n.pivotY; n.pivotY = value; }
      case "Alpha" -> { old = n.alpha; n.alpha = Math.min(1, Math.max(0, value)); value = n.alpha; }
      case "CameraDistance" -> {
        if (!Float.isFinite(value) || value < 0) throw new Vm.Thrown(new IllegalArgumentException("distance must be finite & positive, given=" + value));
        old = n.camera;
        n.camera = value;
      }
      default -> { return null; }
    }
    return old == value ? 0 : 1;
  }

  private static Object get(Node n, String key) {
    return switch (key) {
      case "TranslationX" -> bits(n.x);
      case "TranslationY" -> bits(n.y);
      case "TranslationZ" -> bits(n.z);
      case "Elevation" -> bits(n.elevation);
      case "RotationX" -> bits(n.rotationX);
      case "RotationY" -> bits(n.rotationY);
      case "RotationZ" -> bits(n.rotation);
      case "ScaleX" -> bits(n.scaleX);
      case "ScaleY" -> bits(n.scaleY);
      case "PivotX" -> bits(Float.isNaN(n.pivotX) ? (n.right - n.left) / 2f : n.pivotX);
      case "PivotY" -> bits(Float.isNaN(n.pivotY) ? (n.bottom - n.top) / 2f : n.pivotY);
      case "Alpha" -> bits(n.alpha);
      case "CameraDistance" -> bits(Math.abs(n.camera));
      case "Left" -> n.left;
      case "Top" -> n.top;
      case "Right" -> n.right;
      case "Bottom" -> n.bottom;
      case "Width" -> n.right - n.left;
      case "Height" -> n.bottom - n.top;
      case "ClipToOutline" -> n.clipToOutline ? 1 : 0;
      case "ClipToBounds" -> n.clipToBounds ? 1 : 0;
      case "AmbientShadowColor" -> n.ambient;
      case "SpotShadowColor" -> n.spot;
      case "UseCompositingLayer" -> n.layer ? 1 : 0;
      default -> null;
    };
  }

  private static int position(Node n, int l, int t, int r, int b) {
    boolean changed = n.left != l || n.top != t || n.right != r || n.bottom != b;
    n.left = l;
    n.top = t;
    n.right = r;
    n.bottom = b;
    return changed ? 1 : 0;
  }

  static Object invoke(Vm vm, Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>")) { self.data = new Node(); return null; }
    Node n = (Node) self.data;
    if (name.startsWith("set") && a.length == 1 && a[0] instanceof Integer v && method.startsWith("(F)", name.length())) {
      Object changed = set(n, name.substring(3), f(v));
      if (changed != null) return changed;
    }
    if (a.length == 0 && (name.startsWith("get") || name.startsWith("is"))) {
      Object value = get(n, name.substring(name.startsWith("get") ? 3 : 2));
      if (value != null) return value;
    }
    switch (name) {
      case "beginRecording" -> {
        if (n.recording != null) throw new Vm.Thrown(new IllegalStateException("Recording currently in progress - missing #endRecording() call?"));
        int w = a.length == 2 ? (int) a[0] : n.right - n.left, h = a.length == 2 ? (int) a[1] : n.bottom - n.top;
        n.recording = new GuestCanvas(CANVAS, w, h, new ArrayList<>());
        return n.recording.peer;
      }
      case "endRecording" -> {
        if (n.recording == null) throw new Vm.Thrown(new IllegalStateException("No recording in progress, forgot to call #beginRecording()?"));
        n.ops = n.recording.recorded();
        n.recording.close();
        n.recording = null;
        vm.framework.invalidate();
      }
      case "discardDisplayList" -> n.ops = null;
      case "hasDisplayList" -> { return n.ops == null ? 0 : 1; }
      case "setPosition" -> {
        if (a.length == 1) {
          Obj r = (Obj) a[0];
          return position(n, Geometry.get(r, "left"), Geometry.get(r, "top"), Geometry.get(r, "right"), Geometry.get(r, "bottom"));
        }
        return position(n, (int) a[0], (int) a[1], (int) a[2], (int) a[3]);
      }
      case "offsetLeftAndRight" -> { return position(n, n.left + (int) a[0], n.top, n.right + (int) a[0], n.bottom); }
      case "offsetTopAndBottom" -> { return position(n, n.left, n.top + (int) a[0], n.right, n.bottom + (int) a[0]); }
      case "resetPivot" -> {
        boolean explicit = !Float.isNaN(n.pivotX);
        n.pivotX = n.pivotY = Float.NaN;
        return explicit ? 1 : 0;
      }
      case "isPivotExplicitlySet" -> { return Float.isNaN(n.pivotX) ? 0 : 1; }
      case "setOutline" -> {
        Obj out = (Obj) a[0];
        Shape shape = out == null ? null : (Shape) out.data;
        n.outlineAlpha = out == null || out.fields == null ? 1 : f(out.fields.getOrDefault("alpha", bits(1)));
        boolean same = java.util.Objects.equals(n.outline, shape);
        n.outline = shape;
        return same ? 0 : 1;
      }
      case "hasShadow" -> { return n.z() > 0 && n.outline != null ? 1 : 0; }
      case "setClipToOutline" -> { boolean on = (int) a[0] != 0, same = n.clipToOutline == on; n.clipToOutline = on; return same ? 0 : 1; }
      case "setClipToBounds" -> { boolean on = (int) a[0] != 0, same = n.clipToBounds == on; n.clipToBounds = on; return same ? 0 : 1; }
      case "setClipRect" -> { n.clip = a[0] == null ? null : Geometry.bounds((Obj) a[0]); return 1; }
      case "setHasOverlappingRendering" -> { boolean on = (int) a[0] != 0, same = n.overlapping == on; n.overlapping = on; return same ? 0 : 1; }
      case "hasOverlappingRendering" -> { return n.overlapping ? 1 : 0; }
      case "setUseCompositingLayer" -> {
        boolean on = (int) a[0] != 0, same = n.layer == on && n.layerPaint == a[1];
        n.layer = on;
        n.layerPaint = (Obj) a[1];
        return same ? 0 : 1;
      }
      case "setRenderEffect" -> { boolean same = n.effectPeer == a[0]; n.effectPeer = (Obj) a[0]; return same ? 0 : 1; }
      case "setAmbientShadowColor" -> { boolean same = n.ambient == (int) a[0]; n.ambient = (int) a[0]; return same ? 0 : 1; }
      case "setSpotShadowColor" -> { boolean same = n.spot == (int) a[0]; n.spot = (int) a[0]; return same ? 0 : 1; }
      case "setForceDarkAllowed" -> { boolean on = (int) a[0] != 0, same = n.forceDark == on; n.forceDark = on; return same ? 0 : 1; }
      case "isForceDarkAllowed" -> { return n.forceDark ? 1 : 0; }
      case "setAnimationMatrix", "setStaticMatrix" -> {
        n.animation = null;
        if (a[0] != null) { n.animation = new Obj(Mat.TYPE); n.animation.data = new Mat((Mat) data(a[0])); }
        return 1;
      }
      case "setProjectBackwards", "setProjectionReceiver" -> {
        if ((int) a[0] != 0) throw new UnsupportedOperationException(NODE + "." + method);
        return 0;
      }
      case "getMatrix", "getInverseMatrix" -> {
        Mat m = n.matrix();
        if (name.startsWith("getInverse")) m = m.inverse();
        if (m == null) m = new Mat();
        ((Mat) data(a[0])).setTransform(m);
      }
      case "hasIdentityMatrix" -> { return n.matrix().isIdentity() ? 1 : 0; }
      case "getUniqueId" -> { return (long) System.identityHashCode(n); }
      case "computeApproximateMemoryUsage" -> { return n.ops == null ? 0L : 64L * n.ops.size(); }
      default -> throw new UnsupportedOperationException(NODE + "." + method);
    }
    return null;
  }

  private static final class Recorded {
    int width, height;
    List<Consumer<GuestCanvas>> ops = List.of();
    GuestCanvas recording;
  }

  static Object picture(Obj self, String name, String method, Object[] a) {
    if (name.equals("<init>")) {
      Recorded r = new Recorded();
      if (a.length == 1 && a[0] != null) {
        Recorded from = (Recorded) data(a[0]);
        r.width = from.width;
        r.height = from.height;
        r.ops = List.copyOf(from.ops);
      }
      self.data = r;
      return null;
    }
    Recorded r = (Recorded) self.data;
    switch (name) {
      case "beginRecording" -> {
        if (r.recording != null) throw new Vm.Thrown(new IllegalStateException("Picture already recording, must call #endRecording()"));
        r.width = (int) a[0];
        r.height = (int) a[1];
        r.recording = new GuestCanvas(GuestCanvas.TYPE, r.width, r.height, new ArrayList<>());
        return r.recording.peer;
      }
      case "endRecording" -> {
        if (r.recording == null) return null;
        r.ops = r.recording.recorded();
        r.recording.close();
        r.recording = null;
      }
      case "getWidth" -> { return r.width; }
      case "getHeight" -> { return r.height; }
      case "requiresHardwareAcceleration" -> { return 0; }
      case "draw" -> {
        if (r.recording != null) r.ops = r.recording.recorded();
        ((GuestCanvas) data(a[0])).play(r.ops);
      }
      default -> throw new UnsupportedOperationException(PICTURE + "." + method);
    }
    return null;
  }

  static void picture(GuestCanvas c, Obj picture, Rectangle2D into) {
    Recorded r = (Recorded) picture.data;
    int count = c.save();
    if (into != null) {
      c.concat(AffineTransform.getTranslateInstance(into.getX(), into.getY()));
      if (r.width > 0 && r.height > 0) c.concat(AffineTransform.getScaleInstance(into.getWidth() / r.width, into.getHeight() / r.height));
    }
    c.play(r.ops);
    while (c.saveCount() > count) c.restore();
  }

  static java.awt.image.BufferedImage render(Vm vm, Obj picture, int width, int height) {
    java.awt.image.BufferedImage image = GuestCanvas.buffer(width, height);
    try (GuestCanvas c = new GuestCanvas(GuestCanvas.graphics(image), width, height, null)) {
      if (picture.type.equals(PICTURE)) picture(c, picture, new Rectangle2D.Double(0, 0, width, height));
      else vm.call(picture, "draw", "(Landroid/graphics/Canvas;)V", c.peer);
    }
    return image;
  }
}
