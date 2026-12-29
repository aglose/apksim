package dev.apksim.art;

import dev.apksim.art.Bitmaps.Pixels;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.util.IdentityHashMap;

/** Static wallpapers for one guest. A lock screen without an image of its own follows the home screen. */
final class Wallpaper {
  static final String TYPE = "Landroid/app/WallpaperManager;";
  private static final String COLORS = "Landroid/app/WallpaperColors;", LISTENER = "Landroid/app/WallpaperManager$OnColorsChangedListener;";
  private static final String STREAM = "Ljava/io/InputStream;", FACTORY = "Landroid/graphics/BitmapFactory;";
  private static final int SYSTEM = 1, LOCK = 2, BOTH = SYSTEM | LOCK;
  private static final int WIDTH = 1080, HEIGHT = 1920;

  private static final class Picture {
    final int id, resource;
    final Pixels image;
    private volatile Object colors;

    Picture(int id, Pixels image, int resource) { this.id = id; this.image = image; this.resource = resource; }

    Object colors(Vm vm) {
      // A palette is immutable. Keep it with the picture and sample a thumbnail for the generated default.
      Object known = colors;
      if (known == null) {
        Pixels sample = image == null ? builtIn(63, 112, true, 0, 0) : image;
        colors = known = vm.callStatic(COLORS, "fromBitmap", "(" + Bitmaps.TYPE + ")" + COLORS, Bitmaps.peer(vm, sample));
      }
      return known;
    }
  }

  private record Registration(Object listener, Object handler) {}
  private final IdentityHashMap<Object, Registration> listeners = new IdentityHashMap<>();
  private int next = 1, width, height;
  private Picture home = new Picture(next, null, 0), lock;

  static Object context(Vm vm, String method, Object[] a) {
    String manager = switch (method) {
      case "getWallpaper()" + Drawables.BASE -> "getDrawable()" + Drawables.BASE;
      case "peekWallpaper()" + Drawables.BASE -> "peekDrawable()" + Drawables.BASE;
      case "getWallpaperDesiredMinimumWidth()I" -> "getDesiredMinimumWidth()I";
      case "getWallpaperDesiredMinimumHeight()I" -> "getDesiredMinimumHeight()I";
      case "setWallpaper(" + Bitmaps.TYPE + ")V" -> "setBitmap(" + Bitmaps.TYPE + ")V";
      case "setWallpaper(" + STREAM + ")V" -> "setStream(" + STREAM + ")V";
      case "clearWallpaper()V" -> "clear()V";
      default -> null;
    };
    return manager == null ? Platform.MISSING : call(vm, manager, vm.framework.context.instance(TYPE), a);
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("getInstance(Landroid/content/Context;)" + TYPE)) return vm.framework.context.instance(TYPE);
    if (self == null) return Platform.MISSING;
    return vm.state(Wallpaper.class, guest -> new Wallpaper()).invoke(vm, method, a);
  }

  private static int single(int which) {
    if (which != SYSTEM && which != LOCK) throw Gfx.illegal("Must specify exactly one kind of wallpaper");
    return which;
  }

  private static void require(Vm vm, String permission) {
    if (vm.framework.context.permission(permission) != 0) throw new Vm.Thrown(new SecurityException("Requires " + permission));
  }

  private synchronized Picture picture(int which) { return single(which) == SYSTEM ? home : lock; }

  private Object invoke(Vm vm, String method, Object[] a) {
    switch (method) {
      case "isWallpaperSupported()Z", "isSetWallpaperAllowed()Z" -> { return 1; }
      case "getWallpaperInfo()Landroid/app/WallpaperInfo;", "getWallpaperInfo(I)Landroid/app/WallpaperInfo;" -> {
        if (a.length != 0) single((int) a[0]);
        return null; // no live wallpaper
      }
      case "getDesiredMinimumWidth()I", "getDesiredMinimumHeight()I" -> {
        int side = Math.max(vm.framework.width, vm.framework.height);
        synchronized (this) { return Math.max(side, method.startsWith("getDesiredMinimumWidth") ? width : height); }
      }
      case "suggestDesiredDimensions(II)V" -> {
        require(vm, "android.permission.SET_WALLPAPER_HINTS");
        if ((int) a[0] <= 0 || (int) a[1] <= 0) throw Gfx.illegal("Width and height must be positive");
        synchronized (this) { width = (int) a[0]; height = (int) a[1]; }
        return null;
      }
      case "getBuiltInDrawable()" + Drawables.BASE, "getBuiltInDrawable(I)" + Drawables.BASE,
           "getBuiltInDrawable(IIZFF)" + Drawables.BASE, "getBuiltInDrawable(IIZFFI)" + Drawables.BASE -> {
        if (a.length == 1 || a.length == 6) single((int) a[a.length - 1]);
        Pixels pixels = a.length < 5 ? builtIn() : builtIn((int) a[0], (int) a[1], (int) a[2] != 0, Gfx.f(a[3]), Gfx.f(a[4]));
        return Drawables.bitmap(vm, Bitmaps.peer(vm, pixels));
      }
      case "getDrawable()" + Drawables.BASE, "getDrawable(I)" + Drawables.BASE,
           "peekDrawable()" + Drawables.BASE, "peekDrawable(I)" + Drawables.BASE,
           "getFastDrawable()" + Drawables.BASE, "getFastDrawable(I)" + Drawables.BASE,
           "peekFastDrawable()" + Drawables.BASE, "peekFastDrawable(I)" + Drawables.BASE,
           "getWallpaperFile(I)" + Descriptors.PFD -> {
        Picture p = picture(a.length == 0 ? SYSTEM : (int) a[0]);
        // Current pixels are private even after the caller set the image. Legacy targets see only the factory image.
        AndroidContext context = vm.framework.context;
        if (context.permission("android.permission.READ_WALLPAPER_INTERNAL") != 0 && context.permission(AndroidContext.MANAGE_FILES) != 0) {
          if (vm.framework.targetSdk() >= 34) throw new Vm.Thrown(new SecurityException("Requires " + AndroidContext.MANAGE_FILES));
          p = new Picture(0, null, 0);
        }
        if (p == null) return null;
        Pixels pixels = p.image == null ? builtIn() : p.image;
        if (method.startsWith("getWallpaperFile")) {
          try { return Descriptors.output(vm, Images.encode(pixels, "PNG", 100)); }
          catch (IOException e) { throw new Vm.Thrown(e); }
        }
        // Do not expose the stored bitmap, even to an app allowed to read it.
        return Drawables.bitmap(vm, Bitmaps.peer(vm, p.image == null ? pixels : Bitmaps.convert(pixels, "ARGB_8888", false)));
      }
      case "getWallpaperId(I)I" -> {
        Picture p = picture((int) a[0]);
        return p == null ? -1 : p.id;
      }
      case "getWallpaperColors(I)" + COLORS -> {
        Picture p;
        synchronized (this) { p = single((int) a[0]) == LOCK && lock != null ? lock : home; }
        return p.colors(vm);
      }
      case "addOnColorsChangedListener(" + LISTENER + "Landroid/os/Handler;)V" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("listener"));
        synchronized (this) { listeners.put(a[0], new Registration(a[0], a[1])); }
        return null;
      }
      case "removeOnColorsChangedListener(" + LISTENER + ")V" -> {
        synchronized (this) { listeners.remove(a[0]); }
        return null;
      }
      case "hasResourceWallpaper(I)Z" -> {
        int id = (int) a[0];
        synchronized (this) { return id != 0 && (home.resource == id || lock != null && lock.resource == id) ? 1 : 0; }
      }
      case "clear()V", "clear(I)V", "setResource(I)V", "setResource(II)I",
           "setBitmap(" + Bitmaps.TYPE + ")V", "setBitmap(" + Bitmaps.TYPE + Geometry.RECT + "Z)I", "setBitmap(" + Bitmaps.TYPE + Geometry.RECT + "ZI)I",
           "setStream(" + STREAM + ")V", "setStream(" + STREAM + Geometry.RECT + "Z)I", "setStream(" + STREAM + Geometry.RECT + "ZI)I" -> {
        require(vm, "android.permission.SET_WALLPAPER");
        boolean clear = method.startsWith("clear"), resource = method.startsWith("setResource");
        int which = switch (a.length) {
          case 1 -> clear ? (int) a[0] : BOTH;
          case 2, 4 -> (int) a[a.length - 1];
          default -> BOTH;
        };
        if (which != BOTH) single(which);
        Pixels image = clear ? null : decode(vm, method, a);
        int id = change(vm, which, image, resource ? (int) a[0] : 0);
        return method.endsWith("V") ? null : id;
      }
      default -> { return Platform.MISSING; }
    }
  }

  private static Pixels decode(Vm vm, String method, Object[] a) {
    if (a[0] == null) throw new Vm.Thrown(new NullPointerException("wallpaper"));
    Object bitmap = a[0];
    if (method.startsWith("setStream")) bitmap = vm.callStatic(FACTORY, "decodeStream", "(" + STREAM + ")" + Bitmaps.TYPE, a[0]);
    if (method.startsWith("setResource")) bitmap = vm.callStatic(FACTORY, "decodeResource", "(Landroid/content/res/Resources;I)" + Bitmaps.TYPE,
        vm.framework.context.instance("Landroid/content/res/Resources;"), a[0]);
    if (bitmap == null) throw new Vm.Thrown(new IOException("Cannot decode wallpaper"));
    var source = Bitmaps.image(bitmap);
    if (a.length < 3 || a[1] == null) return Bitmaps.convert(source, "ARGB_8888", false);
    var crop = Geometry.bounds((Obj) a[1]);
    if (crop.isEmpty() || crop.getX() < 0 || crop.getY() < 0 || crop.getMaxX() > source.getWidth() || crop.getMaxY() > source.getHeight())
      throw Gfx.illegal("Invalid wallpaper crop");
    return Bitmaps.crop(source, (int) crop.getX(), (int) crop.getY(), (int) crop.getWidth(), (int) crop.getHeight());
  }

  private int change(Vm vm, int which, Pixels image, int resource) {
    Picture changed;
    Registration[] notify;
    synchronized (this) {
      if (which == LOCK && image == null && lock == null) return -1;
      // Replacing only the home image keeps the old picture visible on the lock screen.
      if (which == SYSTEM && lock == null) lock = home;
      if ((which & SYSTEM) != 0) home = new Picture(++next, image, resource);
      if ((which & LOCK) != 0) lock = which == BOTH || image == null ? null : new Picture(++next, image, resource);
      changed = which == LOCK && lock != null ? lock : home;
      notify = listeners.values().toArray(Registration[]::new);
    }
    Intents event = new Intents();
    event.action = "android.intent.action.WALLPAPER_CHANGED";
    Broadcasts.of(vm).receiveRemote(Intents.peer(event), null, false, 1000, "android", false);
    if (notify.length != 0) {
      Object colors = changed.colors(vm);
      for (Registration r : notify) Tasks.post(vm, r.handler, () -> {
        synchronized (this) { if (listeners.get(r.listener) != r) return; }
        vm.call(r.listener, "onColorsChanged", "(" + COLORS + "I)V", colors, which);
      });
    }
    return changed.id;
  }

  private static Pixels builtIn() { return builtIn(WIDTH, HEIGHT, false, 0, 0); }

  /** A fixed two-tone picture. Generate only the requested crop, independent of the host and of dimension hints. */
  private static Pixels builtIn(int w, int h, boolean fit, float horizontal, float vertical) {
    if (w <= 0 || h <= 0) return builtIn();
    w = Math.min(w, WIDTH);
    h = Math.min(h, HEIGHT);
    float step = fit ? Math.min((float) WIDTH / w, (float) HEIGHT / h) : 1;
    float left = (WIDTH - w * step) * Math.max(0, Math.min(1, horizontal));
    float top = (HEIGHT - h * step) * Math.max(0, Math.min(1, vertical));
    Pixels p = new Pixels(w, h);
    p.density = 0;
    p.mutable = false;
    int[] pixels = Bitmaps.pixels(p);
    for (int y = 0, i = 0; y < h; y++) for (int x = 0; x < w; x++)
      pixels[i++] = top + y * step + (left + x * step) * .5f < HEIGHT / 2 + WIDTH / 4 ? 0xff406d97 : 0xff223c60;
    return p;
  }
}
