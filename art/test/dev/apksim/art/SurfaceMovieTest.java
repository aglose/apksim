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

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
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
