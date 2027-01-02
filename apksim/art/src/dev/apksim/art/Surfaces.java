package dev.apksim.art;

import static dev.apksim.art.GuestCanvas.buffer;
import static dev.apksim.art.GuestCanvas.graphics;

import dev.apksim.art.Vm.Obj;
import java.awt.Graphics2D;
import java.awt.geom.AffineTransform;
import java.awt.image.BufferedImage;

/** SurfaceView and TextureView: views whose pixels the app posts on its own time. */
final class Surfaces {
  static final String TEXTURE = "Landroid/graphics/SurfaceTexture;";
  private Surfaces() {}

  /** Told once per frame, after layout, so buffers follow the size of their views. */
  interface Sized { void sized(); }

  static class Surface extends Widget implements Sized {
    final GuestSurface.Holder surface;
    private boolean onTop;
    Surface(Vm vm, Obj peer) { super(vm, peer); surface = new GuestSurface.Holder(vm); skipDraw = true; }
    @Override void onAttachedToWindow() { super.onAttachedToWindow(); Win win = attachedWin(); if (win != null) win.sized.add(this); vm.framework.invalidate(); }
    @Override void onDetachedFromWindow() { drop(); super.onDetachedFromWindow(); }
    private void drop() { for (Win w : vm.framework.windows.all) w.sized.remove(this); surface.detach(); }
    @Override public void sized() {
      Win win = attachedWin();
      if (win == null || !win.visible || win.root.visibility != 0) surface.detach(); else surface.size(this);
    }
    /** Gone with its window, when the app leaves the screen. It comes back with the window's next layout. */
    @Override void onWindowVisibilityChanged(int v) { super.onWindowVisibilityChanged(v); if (v != 0) surface.detach(); }
    Obj getHolder() { return surface.holder; }
    void setZOrderMediaOverlay(boolean v) { onTop = v; }
    void setZOrderOnTop(boolean v) { onTop = v; }
    void setSecure(boolean v) {}
    void setSurfaceLifecycle(int v) {}
    @Override void dispatchDraw(Obj canvas) {
      GuestCanvas c = (GuestCanvas) canvas.data;
      if (!c.dry || c.recordingView()) c.host(g -> {
        Win win = attachedWin();
        if (win != null && win.childInsets != null) {
          // The crop is in window coordinates, including for transformed SurfaceViews.
          int[] i = win.childInsets;
          if (i[0] >= win.width - i[2] || i[1] >= win.height - i[3]) return;
          var crop = new java.awt.Rectangle(i[0], i[1], win.width - i[0] - i[2], win.height - i[1] - i[3]);
          try { g.clip(global().createInverse().createTransformedShape(crop)); }
          catch (java.awt.geom.NoninvertibleTransformException e) { return; }
        }
        surface.draw(g, width, height);
      });
      super.dispatchDraw(canvas);
    }
    @Override Object getAccessibilityClassName() { return "android.view.SurfaceView"; }
  }

  static final class Texture extends Widget implements Sized, GuestSurface.FrameSink {
    private volatile Obj texture;
    private Object listener;
    private volatile BufferedImage image;
    private final java.util.concurrent.atomic.AtomicBoolean changed = new java.util.concurrent.atomic.AtomicBoolean();
    private GuestCanvas locked;
    private AffineTransform matrix;
    private Obj matrixPeer;
    private int w, h, bufferW, bufferH;
    private boolean opaque = true, own;
    private GuestSurface eglWindow;
    /** Of the Surfaces made of the texture. Kept by what draws into them. */
    private final java.util.Set<GuestSurface> producers = java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());
    private void follow(int w, int h) {
      java.util.List<GuestSurface> all;
      synchronized (producers) { all = java.util.List.copyOf(producers); }
      for (GuestSurface s : all) s.follow(w, h);
    }
    private void add(GuestSurface s) { synchronized (producers) { producers.add(s); } }
    /** EGL can reconnect to the same texture many times. Keep one producer until that texture goes away. */
    synchronized GuestSurface eglWindow(Obj target) {
      if (target != texture) return null;
      if (eglWindow == null) {
        eglWindow = new GuestSurface(vm, bufferW, bufferH, this);
        add(eglWindow);
      }
      return eglWindow;
    }
    /** A Surface whose frames this view shows. */
    void produce(Obj peer) {
      GuestSurface s = new GuestSurface(vm, bufferW, bufferH, this);
      s.producer(peer, texture);
      add(s);
    }
    @Override public void accept(BufferedImage frame, long timestamp) { posted(frame, null); }
    void posted(BufferedImage frame, SoftwareEgl.Pictures pictures) {
      BufferedImage copy = buffer(frame.getWidth(), frame.getHeight());
      copy.getRaster().setDataElements(0, 0, frame.getRaster());
      publish(copy, pictures);
      updated();
    }
    Texture(Vm vm, Obj peer) { super(vm, peer); }
    @Override void onAttachedToWindow() { super.onAttachedToWindow(); Win win = attachedWin(); if (win != null) win.sized.add(this); vm.framework.invalidate(); }
    @Override void onDetachedFromWindow() {
      for (Win win : vm.framework.windows.all) win.sized.remove(this);
      if (texture != null) {
        boolean release = listener == null || (int) vm.call(listener, "onSurfaceTextureDestroyed", "(" + TEXTURE + ")Z", texture) != 0;
        if (locked != null) locked.close();
        locked = null;
        changed.set(false);
        synchronized (this) { texture = null; eglWindow = null; }
        w = h = 0;
        follow(0, 0);
        synchronized (producers) { producers.clear(); }
        if (release) publish(null, null);
      }
      super.onDetachedFromWindow();
    }
    @Override public void sized() {
      if (width <= 0 || height <= 0) return;
      boolean fresh = texture == null;
      if (fresh || width != w || height != h) {
        if (fresh) { texture = vm.allocate(TEXTURE); texture.data = this; }
        w = bufferW = width;
        h = bufferH = height;
        follow(w, h);
        if (listener != null) vm.call(listener, fresh ? "onSurfaceTextureAvailable" : "onSurfaceTextureSizeChanged", "(" + TEXTURE + "II)V", texture, w, h);
      }
      // A listener sees the buffer consumed by this traversal. A producer may have swapped dozens of
      // intermediate buffers while the main thread was busy. Never queue a guest callback for each swap.
      if (changed.getAndSet(false) && listener != null)
        vm.call(listener, "onSurfaceTextureUpdated", "(" + TEXTURE + ")V", texture);
    }
    void setSurfaceTextureListener(Object l) { listener = l; }
    Object getSurfaceTextureListener() { return listener; }
    Obj getSurfaceTexture() { return texture; }
    boolean isAvailable() { return texture != null; }
    boolean isOpaque() { return opaque; }
    synchronized void setOpaque(boolean v) {
      if (opaque != v) {
        opaque = v;
        publish(image, owner);
        invalidate();
      }
    }
    void setDefaultBufferSize(int width, int height) { bufferW = width; bufferH = height; follow(width, height); }
    void setTransform(Obj m) { matrixPeer = m; matrix = m == null ? null : new AffineTransform((AffineTransform) m.data); invalidate(); }
    Obj getTransform(Obj into) {
      Obj out = into != null ? into : vm.construct("Landroid/graphics/Matrix;");
      ((AffineTransform) out.data).setTransform(matrix == null ? new AffineTransform() : matrix);
      return out;
    }
    Obj lockCanvas() { return lockCanvas(null); }
    Obj lockCanvas(Obj dirty) {
      if (texture == null || locked != null) return null;
      if (image == null || image.getWidth() != bufferW || image.getHeight() != bufferH) image = buffer(bufferW, bufferH);
      locked = new GuestCanvas(graphics(image), bufferW, bufferH, null);
      return locked.peer;
    }
    void unlockCanvasAndPost(Obj canvas) {
      if (locked == null || locked.peer != canvas) throw new Vm.Thrown(new IllegalArgumentException("Canvas object must be the same instance that was previously returned by lockCanvas"));
      locked.close();
      locked = null;
      publish(image, null);
      updated();
    }
    private void updated() {
      if (changed.compareAndSet(false, true)) postInvalidate();
    }
    Obj getBitmap() { return getBitmap(width, height); }
    Obj getBitmap(int w, int h) {
      if (image == null || w <= 0 || h <= 0) return null;
      BufferedImage copy = buffer(w, h);
      Graphics2D g = copy.createGraphics();
      try { paint(g, w, h); } finally { g.dispose(); }
      return Bitmaps.peer(vm, copy);
    }
    @Override void setBackground(Obj d) { if (d != null) throw new Vm.Thrown(new UnsupportedOperationException("TextureView doesn't support displaying a background drawable")); }
    // A guest Canvas override can hold its bitmap across swaps or even destroy its
    // EGL window from drawBitmap. Only expose a snapshot, and never hold a lock across it.
    private static final String DRAW = "(Landroid/graphics/Bitmap;Landroid/graphics/Rect;Landroid/graphics/Rect;Landroid/graphics/Paint;)V";
    private SoftwareEgl.Pictures owner;
    private Picture current;

    static final class Picture {
      final Obj bitmap;
      final SoftwareEgl.Pictures owner;
      int readers;

      Picture(Obj bitmap, SoftwareEgl.Pictures owner) { this.bitmap = bitmap; this.owner = owner; }

      void retire() {
        if (owner == null) SoftwareEgl.Pictures.recycle(bitmap);
        else owner.retire(bitmap);
      }
    }

    private synchronized void publish(BufferedImage frame, SoftwareEgl.Pictures pictures) {
      if (current != null && current.readers == 0) current.retire();
      current = null;
      owner = pictures;
      image = frame;
    }

    synchronized Picture acquire() {
      if (image == null) return null;
      if (current == null || current.bitmap.data instanceof Bitmaps.Gone) {
        Obj bitmap = getBitmap(image.getWidth(), image.getHeight());
        ((Bitmaps.Pixels) bitmap.data).mutable = false;
        current = new Picture(bitmap, owner);
      }
      current.readers++;
      return current;
    }

    synchronized void release(Picture picture) {
      if (--picture.readers == 0 && picture != current) picture.retire();
    }

    private void drawTexture(Graphics2D g) {
      if (matrix != null) g.transform(matrix);
      paint(g, width, height);
    }

    @Override void onDraw(Obj canvas) {
      // An attached, manually laid out view may draw before its window's first traversal.
      if (texture == null && attached) sized();
      GuestCanvas c = (GuestCanvas) canvas.data;
      if (c.dry) {
        // The first post may come after this draw. Replay only reads the latest pixels.
        if (c.recordingView()) c.host(this::drawTexture);
        return;
      }
      if (image == null) return;
      if (!vm.hasMethod(canvas, "drawBitmap", DRAW)) {
        c.host(this::drawTexture);
        return;
      }
      Picture picture = acquire();
      if (picture == null) return;
      try {
        Obj dst = vm.construct("Landroid/graphics/Rect;", "(IIII)V", 0, 0, width, height);
        c.save();
        try {
          if (matrix != null) c.concat(matrix);
          vm.call(canvas, "drawBitmap", DRAW, picture.bitmap, null, dst, null);
        } finally { c.restore(); }
      } finally { release(picture); }
    }
    /** The last frame, without its alpha in an opaque view. */
    private void paint(Graphics2D g, int w, int h) {
      BufferedImage frame = image;
      if (frame == null) return;
      if (opaque) {
        // Read raw RGB even if the producer wrote zero alpha. Compositing over black loses those colors.
        var rgb = new java.awt.image.DirectColorModel(24, 0xff0000, 0xff00, 0xff);
        var raster = java.awt.image.Raster.createPackedRaster(frame.getRaster().getDataBuffer(),
            frame.getWidth(), frame.getHeight(), frame.getWidth(), rgb.getMasks(), null);
        frame = new BufferedImage(rgb, raster, false, null);
      }
      g.drawImage(frame, 0, 0, w, h, null);
    }
    @Override Object getAccessibilityClassName() { return "android.view.TextureView"; }
  }
}
