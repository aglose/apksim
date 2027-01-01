package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.nio.charset.StandardCharsets;

/** NativeActivity. The NDK struct, callback table, paths and saved-state buffers
 * are all in the interpreter's guest address space. No host native library is ever loaded here. */
final class NativeActivity {
  static final String TYPE = "Landroid/app/NativeActivity;";
  private static final String SAVED = "android:native_state";
  private static final int SIZE = 80, CALLBACKS = 128;
  private final ArmRuntime arm;
  private final ArmMemory mem;
  private final Screen screen;
  // A guest may return a temporary override context's manager. Keep it alive for the native handle.
  private final Object manager;
  private final long activity, global;
  private int width, height;
  private GuestSurface surface;
  private long window;
  private ArmInput.Queue input;
  private int format = 4; // RGB_565

  private static String metadata(Screen s, String key, String otherwise) {
    // An alias may override just the library or just the entry point.
    Object value = s.info == null ? null : s.info.metadata().get(key);
    if (value == null) {
      var target = s.fw.manifest.component(false, s.name());
      if (target != null) value = target.metadata().get(key);
    }
    if (value instanceof ArtManifest.Reference ref) value = s.vm.resources.text(ref.id());
    return value == null ? otherwise : value.toString();
  }

  private static Vm.Thrown unavailable(String error) {
    return new Vm.Thrown(new UnsatisfiedLinkError("Unable to load native library: " + error));
  }

  static void dispatch(Screen screen, String method, Object[] args) {
    if (method.equals("onCreate(Landroid/os/Bundle;)V")) {
      var arm = screen.vm.natives.armRuntime();
      if (arm == null) throw unavailable("NativeActivity needs its ARM64 library: the APK has none, or --no-native keeps it out");
      String library = metadata(screen, "android.app.lib_name", "main");
      String symbol = metadata(screen, "android.app.func_name", "ANativeActivity_onCreate");
      if (screen.vm.natives.skipped("lib" + library + ".so"))
        throw unavailable("lib/" + screen.vm.natives.abi() + "/lib" + library + ".so is skipped (--skip-library)");
      arm.mem.idle.enter();
      try {
        arm.load(library);
        long entry = arm.elf.symbol(arm.elf.load(library), symbol);
        if (entry == 0) throw unavailable(library + " has no " + symbol);
        NativeActivity made = new NativeActivity(screen, arm);
        screen.nativeActivity = made;
        try {
          made.create(entry, (Obj) args[0]);
        } catch (RuntimeException | Error failure) {
          made.release();
          throw failure;
        }
      } catch (UnsatisfiedLinkError e) {
        throw unavailable(e.getMessage());
      } finally { arm.mem.idle.leave(); }
    } else if (screen.nativeActivity != null) screen.nativeActivity.event(method, args);
  }

  private NativeActivity(Screen screen, ArmRuntime arm) {
    this.screen = screen;
    this.arm = arm;
    mem = arm.mem;
    ArmRuntime.State state = arm.state();
    String pkg = arm.packageName();
    String[] paths = {"/data/user/0/" + pkg + "/files", "/storage/emulated/0/Android/data/" + pkg + "/files",
        "/storage/emulated/0/Android/obb/" + pkg};
    for (String path : paths) screen.vm.storage.directory(path);
    byte[] strings = (String.join("\0", paths) + "\0").getBytes(StandardCharsets.UTF_8);
    int frame = state.refs.push();
    long assets;
    try {
      manager = screen.vm.call(screen.activity, "getAssets", "()Landroid/content/res/AssetManager;");
      assets = arm.libc.assets.call("AAssetManager_fromJava", new long[]{state.env, state.refs.local(manager)}, state);
    } finally { state.refs.pop(frame); }
    activity = mem.allocate(SIZE + CALLBACKS + strings.length);
    mem.put(activity, new byte[SIZE + CALLBACKS]);
    long path = activity + SIZE + CALLBACKS;
    mem.put(path, strings);
    global = arm.jni.global(screen.activity);
    mem.write(activity, 8, activity + SIZE);
    mem.write(activity + 8, 8, arm.javaVM);
    mem.write(activity + 16, 8, state.env);
    mem.write(activity + 24, 8, global);
    mem.write(activity + 32, 8, path);
    path += paths[0].getBytes(StandardCharsets.UTF_8).length + 1;
    mem.write(activity + 40, 8, path);
    mem.write(activity + 48, 4, ArtManifest.DEVICE_SDK);
    mem.write(activity + 64, 8, assets);
    mem.write(activity + 72, 8, path + paths[1].getBytes(StandardCharsets.UTF_8).length + 1);
  }

  private void create(long entry, Obj saved) {
    arm.libc.activities.put(activity, this);
    byte[] bytes = saved == null ? null : (byte[]) screen.vm.call(saved, "getByteArray", "(Ljava/lang/String;)[B", SAVED);
    if (bytes == null || bytes.length == 0) arm.function(entry, activity, 0, 0);
    else {
      long address = mem.allocate(bytes.length);
      try {
        mem.put(address, bytes);
        arm.function(entry, activity, address, bytes.length);
      } finally { mem.free(address); }
    }
  }

  /** Index in ANativeActivityCallbacks, each member a 64-bit function pointer. */
  private long call(int index, long arg) {
    long function = mem.read(activity + SIZE + 8L * index, 8);
    return function == 0 ? 0 : arm.function(function, activity, arg);
  }

  private void save(Obj out) {
    long size = mem.allocate(8);
    try {
      mem.write(size, 8, 0);
      long pointer = call(2, size);
      if (pointer == 0) return;
      try {
        long n = mem.read(size, 8);
        if (n < 0 || n > 16 << 20) throw new IllegalArgumentException("invalid NativeActivity state size");
        screen.vm.call(out, "putByteArray", "(Ljava/lang/String;[B)V", SAVED, mem.get(pointer, (int) n));
      } finally { mem.free(pointer); }
    } finally { mem.free(size); }
  }

  private void content() {
    if (width == screen.fw.width && height == screen.fw.height) return;
    width = screen.fw.width;
    height = screen.fw.height;
    long rect = mem.allocate(16);
    try {
      mem.write(rect, 8, 0);
      mem.write(rect + 8, 4, width);
      mem.write(rect + 12, 4, height);
      call(13, rect);
    } finally { mem.free(rect); }
  }

  void post(String name, int a, int b) {
    screen.fw.loopers.postMain(() -> {
      if (screen.nativeActivity != this) return;
      switch (name) {
        case "ANativeActivity_finish" -> screen.finish();
        case "ANativeActivity_setWindowFlags" -> screen.window.setFlags(a, a | b);
        case "ANativeActivity_setWindowFormat" -> {
          screen.window.setFormat(a);
          screen.fw.invalidate();
        }
        case "ANativeActivity_showSoftInput" -> screen.fw.keyboard(true);
        case "ANativeActivity_hideSoftInput" -> screen.fw.keyboard(false);
      }
    });
  }

  void layout(int w, int h) {
    if (w <= 0 || h <= 0 || !screen.started) return;
    int requested = screen.window.params.format;
    int next = requested == 1 || requested == 2 ? requested : 4;
    boolean creating = surface == null;
    if (!creating && surface.width() == w && surface.height() == h && format == next) return;
    mem.idle.enter();
    try {
      format = next;
      if (input == null && mem.read(activity + SIZE + 8L * 11, 8) != 0) {
        input = arm.libc.input.create(screen);
        call(11, input.handle);
      }
      if (creating) surface = GuestSurface.activity(screen.vm);
      surface.follow(w, h);
      if (creating) window = arm.libc.windows.acquire(surface);
      arm.libc.windows.format(window, format);
      if (creating) call(7, window);
      call(8, window);
      content();
      call(9, window);
    } finally { mem.idle.leave(); }
  }

  boolean input(Object event) {
    return input != null && screen.resumed && input.offer(event);
  }

  void draw(GuestCanvas c, int w, int h) {
    if (surface != null) c.host(g -> surface.draw(g, w, h));
  }

  private void disconnect() {
    if (surface == null) return;
    try { call(10, window); }
    finally {
      surface.detach();
      arm.libc.windows.release(window);
      surface = null;
      window = 0;
    }
  }

  private void release() {
    arm.libc.activities.remove(activity);
    screen.nativeActivity = null;
    arm.jni.releaseGlobal(global);
    mem.free(activity);
  }

  private void event(String method, Object[] args) {
    mem.idle.enter();
    try {
      switch (method) {
        case "onStart()V" -> call(0, 0);
        case "onResume()V" -> call(1, 0);
        case "onSaveInstanceState(Landroid/os/Bundle;)V" -> save((Obj) args[0]);
        case "onPause()V" -> call(3, 0);
        case "onStop()V" -> { disconnect(); call(4, 0); }
        case "onDestroy()V" -> {
          try {
            disconnect();
            if (input != null) {
              try { call(12, input.handle); }
              finally { input.close(); input = null; }
            }
            call(5, 0);
          } finally {
            if (input != null) input.close();
            release();
          }
        }
        case "onWindowFocusChanged(Z)V" -> {
          if ((int) args[0] != 0) content();
          call(6, (int) args[0]);
        }
        case "onConfigurationChanged(Landroid/content/res/Configuration;)V" -> {
          call(14, 0);
          if (width != 0) content();
        }
        case "onLowMemory()V" -> call(15, 0);
      }
    } finally { mem.idle.leave(); }
  }
}
