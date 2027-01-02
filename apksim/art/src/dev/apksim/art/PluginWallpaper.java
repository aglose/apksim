package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermission;
import java.time.ZonedDateTime;
import java.util.HashSet;
import java.util.Set;

/** An AndroidX runtime APK supplies code, the selected format APK supplies resources.
 * Only host images cross this boundary. The renderer has no app objects or plugin registry. */
public final class PluginWallpaper implements AutoCloseable {
  private static final String W = "Landroidx/wear/watchface/";
  private static final String STYLE = W + "style/CurrentUserStyleRepository;";
  private static final String SCHEMA = W + "style/UserStyleSchema;";
  private static final String MANAGER = W + "ComplicationSlotsManager;";
  private static final String STATE = W + "WatchState;";
  private static final String CONT = "Lkotlin/coroutines/Continuation;";
  private static final String MODE = W + "DrawMode;", PARAMS = W + "RenderParameters;", LAYER = W + "style/WatchFaceLayer;";

  public static final class Runtime {
    private final Apk code;

    Runtime(Path path) throws IOException {
      try {
        for (var permission : Files.getPosixFilePermissions(path))
          if (permission == PosixFilePermission.OWNER_WRITE || permission == PosixFilePermission.GROUP_WRITE
              || permission == PosixFilePermission.OTHERS_WRITE) throw new SecurityException("runtime APK must be read-only");
      } catch (UnsupportedOperationException e) {
        if (Files.isWritable(path)) throw new SecurityException("runtime APK must be read-only");
      }
      code = Apk.read(path);
    }

    public boolean supports(String name) {
      String type = name.replace('.', '/');
      Set<String> seen = new HashSet<>();
      while (type != null && seen.add(type)) {
        String parent = null;
        for (var dex : code.files()) {
          int def = dex.classDefIndex(type);
          if (def >= 0) { parent = dex.superclassOf(def); break; }
        }
        if ("androidx/wear/watchface/WatchFaceRuntimeService".equals(parent)) return true;
        type = parent;
      }
      return false;
    }

    public PluginWallpaper open(String name, Path face, int width, int height) throws IOException {
      if (!supports(name)) throw new IllegalArgumentException("not a WatchFaceRuntimeService");
      var index = new ApkIndex(face);
      var manifest = Apk.manifest(index);
      String pkg = manifest.packageName();
      Vm vm = new Vm(code.files(), pkg);
      vm.networkAllowed = vm.network = false;
      PluginWallpaper session = new PluginWallpaper(vm);
      try {
        vm.resources.configure(face, index, "en-US");
        vm.framework.manifest = manifest;
        vm.framework.device("watch");
        vm.framework.noActivity = true;
        vm.framework.application(null);
        session.start("L" + name.replace('.', '/') + ";", pkg, width, height);
        return session;
      } catch (Throwable t) {
        session.close();
        throw t;
      }
    }
  }

  private final Vm vm;
  private Object service, renderer, assets;
  private PluginWallpaper(Vm vm) { this.vm = vm; }

  private void start(String type, String pkg, int width, int height) {
    service = vm.construct(type);
    vm.call(service, "attachBaseContext", "(Landroid/content/Context;)V", vm.allocate("Landroid/content/Context;"));
    vm.call(service, "onCreate", "()V");
    Object schema = vm.call(service, "createUserStyleSchema", "(Ljava/lang/String;)" + SCHEMA, pkg);
    Object styles = vm.construct(STYLE, "(" + SCHEMA + ")V", schema);
    Object slots = vm.call(service, "createComplicationSlotsManager", "(" + STYLE + "Ljava/lang/String;)" + MANAGER, styles, pkg);
    Object watch = vm.call(vm.construct(W + "MutableWatchState;"), "asWatchState", "()" + STATE);
    Vm.Obj holder = new Vm.Obj("Landroid/view/SurfaceHolder;");
    holder.data = new Dynamic.Target() {
      public boolean matches(String key) { return true; }
      public Object call(Vm vm, String key, Object[] words) {
        if (key.startsWith("getSurfaceFrame(")) return Rects.make(vm, 0, 0, width, height);
        if (key.startsWith("addCallback(") || key.startsWith("removeCallback(")) return null;
        throw new UnsupportedOperationException(key);
      }
    };
    // CanvasRenderer2 factories that finish synchronously don't resume a continuation.
    Object face = vm.call(service, "createWatchFace", "(Landroid/view/SurfaceHolder;" + STATE + MANAGER + STYLE
        + "Ljava/lang/String;" + CONT + ")Ljava/lang/Object;", holder, watch, slots, styles, pkg, null);
    renderer = vm.call(face, "getRenderer", "()" + W + "Renderer;");
    assets = vm.call(renderer, "createSharedAssets", "(" + CONT + ")Ljava/lang/Object;", new Object[]{null});
  }

  public BufferedImage render(int width, int height, boolean ambient) {
    Object params = vm.construct(PARAMS, "(" + MODE + "Ljava/util/Set;)V",
        vm.callField(MODE, ambient ? "AMBIENT" : "INTERACTIVE", MODE), Set.of(vm.callField(LAYER, "BASE", LAYER)));
    vm.call(renderer, "setRenderParameters$watchface_release", "(" + PARAMS + ")V", params);
    BufferedImage image = Scratch.image(width, height);
    GuestCanvas.window(image, canvas -> {
      vm.call(renderer, "render", "(Landroid/graphics/Canvas;Landroid/graphics/Rect;Ljava/time/ZonedDateTime;"
          + W + "Renderer$SharedAssets;)V", canvas.peer, Rects.make(vm, 0, 0, width, height), ZonedDateTime.now(), assets);
    });
    return image;
  }

  @Override public void close() {
    try (var db = vm.framework.database; var threads = vm.threads) {
      for (Object obj : new Object[]{renderer, assets, service}) if (obj != null) {
        try { vm.call(obj, "onDestroy", "()V"); }
        catch (Throwable e) { System.err.println("[apksim] watch face cleanup: " + e); }
      }
    }
  }
}
