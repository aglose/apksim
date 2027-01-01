package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;

/** android.view.PixelCopy: what a window or a surface shows, scaled into a bitmap. */
final class PixelCopies implements Hosts.Peer {
  static final String TYPE = "Landroid/view/PixelCopy;", REQUEST = "Landroid/view/PixelCopy$Request;", BUILDER = "Landroid/view/PixelCopy$Request$Builder;", RESULT = "Landroid/view/PixelCopy$Result;";
  private static final String LISTENER = "Landroid/view/PixelCopy$OnPixelCopyFinishedListener;";
  private static final int NO_DATA = 3, INVALID = 4;
  static {
    Hosts.host(TYPE, PixelCopies.class);
    Hosts.host(REQUEST, Request.class);
    Hosts.host(BUILDER, Request.class);
    Hosts.host(RESULT, Result.class);
  }
  static void hosts() {}
  PixelCopies(Vm vm, Obj peer) {}

  static void request(Vm vm, Obj from, Obj into, Object listener, Obj handler) { request(vm, from, null, into, listener, handler); }
  static void request(Vm vm, Obj from, Obj rect, Obj into, Object listener, Obj handler) {
    if (into == null) throw new Vm.Thrown(new IllegalArgumentException("Bitmap cannot be null"));
    int status = copy(vm, from, rect == null ? null : Rects.get(rect), Bitmaps.image(into));
    vm.call(handler, "post", "(Ljava/lang/Runnable;)Z", Loopers.task(() -> vm.call(listener, "onPixelCopyFinished", "(I)V", status)));
  }
  static void request(Vm vm, Obj request, Obj executor, Object listener) {
    Request r = (Request) request.data;
    BufferedImage into = r.into == null ? null : Bitmaps.image(r.into);
    Obj made = r.into;
    if (into == null) {
      int[] size = r.rect == null ? size(vm, r.from) : new int[] {r.rect[2] - r.rect[0], r.rect[3] - r.rect[1]};
      if (size[0] > 0 && size[1] > 0) { into = GuestCanvas.buffer(size[0], size[1]); made = Bitmaps.peer(vm, into); }
    }
    Obj out = vm.allocate(RESULT);
    Result result = new Result(vm, out);
    out.data = result;
    result.status = into == null ? INVALID : copy(vm, r.from, r.rect, into);
    result.bitmap = made;
    Obj run = Loopers.task(() -> vm.call(listener, "accept", "(Ljava/lang/Object;)V", out));
    vm.call(executor, "execute", "(Ljava/lang/Runnable;)V", run);
  }

  static final class Result implements Hosts.Peer {
    int status;
    Obj bitmap;
    Result(Vm vm, Obj peer) {}
    int getStatus() { return status; }
    Obj getBitmap() { if (status != 0) throw new Vm.Thrown(new IllegalStateException("Copy request didn't succeed, status = " + status)); return bitmap; }
  }
  /** The request and what builds it. */
  static final class Request implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Obj from, into;
    private int[] rect;
    Request(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    private static Obj of(Vm vm, Obj from) {
      Obj p = vm.allocate(BUILDER);
      Request r = new Request(vm, p);
      p.data = r;
      r.from = from;
      return p;
    }
    static Obj ofWindow(Vm vm, Obj window) { return of(vm, window); }
    static Obj ofSurface(Vm vm, Obj surface) { return of(vm, surface); }
    Request setSourceRect(Obj r) { rect = r == null ? null : Rects.get(r); return this; }
    Request setDestinationBitmap(Obj b) { into = b; return this; }
    Obj getDestinationBitmap() { return into; }
    Obj getSourceRect() { return rect == null ? null : Rects.make(vm, rect[0], rect[1], rect[2], rect[3]); }
    Obj build() {
      Obj p = vm.allocate(REQUEST);
      Request r = new Request(vm, p);
      p.data = r;
      r.from = from;
      r.into = into;
      r.rect = rect;
      return p;
    }
  }

  private static Win window(Vm vm, Obj from) {
    if (from.data instanceof PhoneWindow w) return w.win;
    if (from.data instanceof Widget v && !(v instanceof Surfaces.Surface)) return v.attachedWin();
    return null;
  }
  /** A SurfaceView's is its holder's Surface, which the app may have released. */
  private static GuestSurface surface(Obj from) { return (from.data instanceof Surfaces.Surface v ? v.surface.surface : from).data instanceof GuestSurface s ? s : null; }
  private static int[] size(Vm vm, Obj from) {
    Win win = window(vm, from);
    if (win != null) return new int[] {win.width, win.height};
    GuestSurface s = surface(from);
    return s == null || !s.valid() ? new int[2] : new int[] {s.width(), s.height()};
  }
  private static int copy(Vm vm, Obj from, int[] rect, BufferedImage into) {
    int[] size = size(vm, from);
    if (size[0] <= 0 || size[1] <= 0) {
      if (from.data instanceof PhoneWindow) throw new Vm.Thrown(new IllegalArgumentException("Window doesn't have a backing surface!"));
      if (from.data instanceof Surfaces.Surface || from.data instanceof GuestSurface || from.type.equals(GuestSurface.SURFACE)) throw new Vm.Thrown(new IllegalArgumentException("Surface isn't valid, source.isValid() == false"));
      throw new UnsupportedOperationException(TYPE + ".request of " + from.type);
    }
    int l = rect == null ? 0 : rect[0], t = rect == null ? 0 : rect[1], w = rect == null ? size[0] : rect[2] - l, h = rect == null ? size[1] : rect[3] - t;
    if (w <= 0 || h <= 0) throw new Vm.Thrown(new IllegalArgumentException("sourceRect is empty"));
    BufferedImage shot = GuestCanvas.buffer(size[0], size[1]);
    Win win = window(vm, from);
    if (win != null) {
      GuestCanvas.window(shot, c -> {
        c.concat(java.awt.geom.AffineTransform.getTranslateInstance(-win.x, -win.y));
        win.draw(c);
      });
    } else {
      GuestSurface s = surface(from);
      if (!s.painted()) return NO_DATA;
      Graphics2D g = shot.createGraphics();
      try { s.draw(g, size[0], size[1]); } finally { g.dispose(); }
    }
    Graphics2D g = into.createGraphics();
    try {
      g.setComposite(java.awt.AlphaComposite.Src);
      g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.drawImage(shot, 0, 0, into.getWidth(), into.getHeight(), l, t, l + w, t + h, null);
    } finally { g.dispose(); }
    return 0;
  }
}
