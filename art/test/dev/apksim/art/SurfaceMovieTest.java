package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.awt.image.BufferedImage;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** Surface producers can post between traversals. Replaying a movie must leave their notices alone. */
public final class SurfaceMovieTest {
  private static final int RED = 0xffff0000, GREEN = 0xff00ff00, BLUE = 0xff0000ff;

  private static void check(boolean ok, String message) {
    if (!ok) throw new AssertionError(message);
  }

  private static void pixel(BufferedImage frame, int x, int y, int color) {
    check(frame != null, "missing frame");
    int actual = frame.getRGB(x, y);
    check(actual == color, x + "," + y + " got " + Integer.toHexString(actual) + " expected " + Integer.toHexString(color));
  }

  /** A non-square decoder frame, even on hosts without a video codec. */
  private static void video(Vm vm) {
    int[] frame = {RED, GREEN, BLUE, BLUE, RED, GREEN};
    BufferedImage[] shown = new BufferedImage[1];
    GuestSurface display = new GuestSurface(vm, 2, 3, image -> shown[0] = image, true);
    display.video(frame, 3, 2, -90, 1);
    pixel(shown[0], 0, 0, BLUE);
    pixel(shown[0], 1, 2, BLUE);
    pixel(shown[0], 1, 0, GREEN);
    display.video(frame, 3, 2, 45, 2); // only whole quarter turns count
    pixel(shown[0], 0, 0, RED);

    String type = "Landroid/media/ImageReader;";
    Object reader = vm.callStatic(type, "newInstance", "(IIII)" + type, 1, 1, 35, 2);
    Obj surface = (Obj) vm.call(reader, "getSurface", "()" + GuestSurface.SURFACE);
    ((GuestSurface) surface.data).video(frame, 3, 2, 90, 2345);
    Object image = vm.call(reader, "acquireNextImage", "()Landroid/media/Image;");
    check((int) vm.call(reader, "getWidth", "()I") == 1, "reader default changed");
    check((int) vm.call(image, "getWidth", "()I") == 3 && (int) vm.call(image, "getHeight", "()I") == 2, "decoded size");
    check((long) vm.call(image, "getTimestamp", "()J") == 2345, "decoded timestamp");
    Object[] planes = (Object[]) vm.call(image, "getPlanes", "()[Landroid/media/Image$Plane;");
    java.nio.ByteBuffer y = (java.nio.ByteBuffer) vm.call(planes[0], "getBuffer", "()Ljava/nio/ByteBuffer;");
    check(y.remaining() == 6 && y.get(0) == 82 && y.get(2) == 41, "unrotated red and blue luma");
    check((int) vm.call(planes[1], "getRowStride", "()I") == 4, "odd chroma stride");
    vm.call(image, "close", "()V");
    vm.call(reader, "close", "()V");
  }

  private static void renderer(Vm vm) {
    List<String> events = new ArrayList<>();
    GuestSurface target = new GuestSurface(vm, 4, 3, image -> events.add("post"));
    String type = "Landroid/graphics/HardwareRenderer;";
    Obj renderer = vm.construct(type);
    vm.call(renderer, "setSurface", "(" + GuestSurface.SURFACE + ")V", target.surface);
    Object request = vm.call(renderer, "createRenderRequest", "()" + SurfaceRenderer.REQUEST);
    vm.call(request, "setFrameCommitCallback", "(Ljava/util/concurrent/Executor;Ljava/lang/Runnable;)" + SurfaceRenderer.REQUEST,
        (java.util.concurrent.Executor) Runnable::run, (Runnable) () -> events.add("commit"));
    vm.call(renderer, "stop", "()V");
    check((int) vm.call(request, "syncAndDraw", "()I") == 4 && events.isEmpty(), "stopped renderer drew");
    vm.call(renderer, "start", "()V");
    check((int) vm.call(request, "syncAndDraw", "()I") == 0, "render failed");
    check(events.equals(List.of("post", "commit")), "commit order " + events);
    vm.call(renderer, "destroy", "()V");
    check((int) vm.call(request, "syncAndDraw", "()I") == 2 && target.valid(), "destroy lost the app's Surface");
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    video(vm);
    renderer(vm);
    Windows windows = vm.framework.windows;
    vm.framework.launch(Framework.ACTIVITY);
    Screen screen = vm.framework.stack.element();
    Group panel = Views.make(vm, Framework.FRAME, screen.activity, Group.class);
    panel.setBackgroundColor(BLUE);
    Surfaces.Surface surface = Views.make(vm, GuestSurface.VIEW, screen.activity, Surfaces.Surface.class);
    Surfaces.Texture texture = Views.make(vm, "Landroid/view/TextureView;", screen.activity, Surfaces.Texture.class);
    panel.addView(surface, Views.frame(vm, 16, 16));
    panel.addView(texture, Views.frame(vm, 16, 16));
    texture.setTranslationX(20);
    Obj matrix = new Obj("Landroid/graphics/Matrix;");
    matrix.data = AffineTransform.getTranslateInstance(4, 0);
    texture.setTransform(matrix);
    vm.call(surface.getHolder(), "setFixedSize", "(II)V", 1, 1);
    Lp.Window params = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    params.init(48, 24, 20, 500, 1000, 8, -3);
    Win win = windows.add(panel, params, screen);
    vm.movies = new TestMovies(new TestMovies.Config(Path.of("."), false, 48, 24, 10), "Fixture", "surfaces");
    windows.frame(); // Both views are clean before their first post.
    int x = win.x, y = win.y + 8;
    BufferedImage empty = windows.movieFrame();
    pixel(empty, x + 8, y, BLUE);
    pixel(empty, x + 28, y, BLUE);

    List<String> notices = new ArrayList<>();
    Obj listener = new Obj("Landroid/view/TextureView$SurfaceTextureListener;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onSurfaceTexture"); }
      public Object call(Vm vm, String key, Object[] words) { notices.add(key.substring(0, key.indexOf('('))); return null; }
    };
    texture.setSurfaceTextureListener(listener);
    GuestSurface producer = texture.eglWindow(texture.getSurfaceTexture());
    surface.surface.post(new int[]{RED}, 1, 1, 1);
    producer.post(new int[]{GREEN & 0xffffff}, 1, 1, 1); // opaque texture ignores producer alpha
    BufferedImage first = windows.movieFrame();
    pixel(first, x + 8, y, RED);
    pixel(first, x + 22, y, BLUE);
    pixel(first, x + 28, y, GREEN);
    pixel(first, x + 38, y, BLUE);
    surface.surface.post(new int[]{GREEN}, 1, 1, 1);
    producer.post(new int[]{RED}, 1, 1, 1);
    BufferedImage next = windows.movieFrame();
    pixel(next, x + 8, y, GREEN);
    pixel(next, x + 28, y, RED);
    pixel(first, x + 28, y, GREEN);
    check(notices.isEmpty(), "capture delivered " + notices);
    windows.frame();
    pixel(windows.movieFrame(), x + 28, y, RED);
    windows.frame();
    check(notices.equals(List.of("onSurfaceTextureUpdated")), "expected one update, got " + notices);
    // Child bounding insets crop only the SurfaceView. The ordinary texture still draws.
    Object control = vm.call(surface.peer, "getRootSurfaceControl", "()Landroid/view/AttachedSurfaceControl;");
    String rect = "(Landroid/graphics/Rect;)V";
    try {
      vm.call(control, "setChildBoundingInsets", rect, Rects.make(vm, -1, 0, 0, 0));
      throw new AssertionError("negative crop inset accepted");
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t;
    }
    Obj crop = Rects.make(vm, 8, 0, 24, 0);
    vm.call(control, "setChildBoundingInsets", rect, crop);
    Rects.set(crop, 0, 0, 0, 0);
    windows.frame();
    BufferedImage cropped = windows.movieFrame();
    pixel(cropped, x + 7, y, BLUE);
    pixel(cropped, x + 8, y, GREEN);
    pixel(cropped, x + 28, y, RED);
    vm.call(control, "setChildBoundingInsets", rect, crop);
    windows.frame();
    pixel(windows.movieFrame(), x + 7, y, GREEN);
    vm.movies.finish(false);
    System.out.println("surface movie pixels and texture updates passed");
  }
}
