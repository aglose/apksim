package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;

/** Java EGL14 and translated ARM64 share a software display. EGL10 uses its own binding.
 * A GL call without a current context does nothing and is logged once per thread, as on a phone. */
final class NoGpu {
  static final String KHRONOS = "Ljavax/microedition/khronos/";
  private static final String CONTEXT = KHRONOS + "egl/EGLContext;", IMPL = KHRONOS + "egl/EGL11;",
      GL = KHRONOS + "opengles/GLImpl;";
  private static java.util.Set<String> es2;
  private static final java.util.Set<Long> TOLD = java.util.concurrent.ConcurrentHashMap.newKeySet();

  static boolean answers(String owner) {
    return owner.startsWith(KHRONOS) || owner.startsWith("Landroid/opengl/EGL") || owner.startsWith("Landroid/opengl/GLES");
  }

  /** EGL_NO_DISPLAY and its kind: one object each. */
  static Object field(Vm vm, FieldRef f) {
    if (!answers(f.owner()) || !f.name().startsWith("EGL_")) return Platform.MISSING;
    if (f.name().equals("EGL_DEFAULT_DISPLAY")) return f.type().equals("I") ? 0 : vm.framework.context.instance("Ljava/lang/Object;");
    return f.name().startsWith("EGL_NO_") ? none(vm, f.type()) : Platform.MISSING;
  }

  private static synchronized boolean es2(String name) {
    if (es2 == null) {
      es2 = new java.util.HashSet<>();
      for (Members.Member m : Members.of("Landroid/opengl/GLES20;")) es2.add(m.name());
    }
    return es2.contains(name);
  }

  private static Obj none(Vm vm, String type) { return vm.framework.context.instance(type); }

  // EGL10 has differently typed handles. A query of a native binding must keep its original
  // display and surface even after the application switches bindings.
  private record Current(Obj original) {}

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    if (owner.equals("Landroid/opengl/EGL14;") && name.startsWith("egl")
        || owner.equals("Landroid/opengl/EGLExt;") && name.equals("eglPresentationTimeANDROID"))
      return vm.framework.graphics.egl.call(vm, name, method.substring(method.indexOf(')') + 1), a);
    if (name.equals("getNativeHandle") || name.equals("getHandle")) {
      int id = owner.startsWith(KHRONOS) ? (self.data instanceof SoftwareEgl.Handle h ? h.id : 0)
          : vm.framework.graphics.egl.nativeHandle(self);
      return method.endsWith("J") ? (Object) (long) id : (Object) id;
    }
    if (owner.equals(CONTEXT) && name.equals("getEGL")) return none(vm, IMPL);
    if (owner.equals(CONTEXT) && name.equals("getGL")) return none(vm, GL); // one object for every context, as its calls go to the current one
    if (owner.startsWith(KHRONOS) && name.startsWith("egl")) {
      // EGL10 takes whole arrays. Supply the offsets that EGL14 takes explicitly.
      Object[] args = switch (name) {
        case "eglGetDisplay" -> new Object[]{a[0] == vm.framework.context.instance("Ljava/lang/Object;") ? 0 : -1};
        case "eglInitialize" -> new Object[]{a[0], a[1], 0, a[1], 1};
        case "eglChooseConfig" -> new Object[]{a[0], a[1], 0, a[2], 0, a[3], a[4], 0};
        case "eglGetConfigs" -> new Object[]{a[0], a[1], 0, a[2], a[3], 0};
        case "eglCreateContext", "eglCreateWindowSurface", "eglGetConfigAttrib", "eglQueryContext", "eglQuerySurface" ->
            new Object[]{a[0], a[1], a[2], a[3], 0};
        case "eglCreatePbufferSurface" -> new Object[]{a[0], a[1], a[2], 0};
        default -> a;
      };
      String type = method.substring(method.indexOf(')') + 1);
      SoftwareEgl egl = vm.framework.graphics.egl;
      if (name.startsWith("eglGetCurrent") && egl.current()) {
        Obj original = (Obj) egl.call(vm, name, type, args);
        if (!(original.data instanceof SoftwareEgl.Handle)) return none(vm, type);
        synchronized (original) {
          SoftwareEgl.Handle h = (SoftwareEgl.Handle) original.data;
          if (h.legacy == null) {
            h.legacy = vm.allocate(type);
            h.legacy.data = new Current(original);
          }
          return h.legacy;
        }
      }
      if (args.length > 0 && args[0] instanceof Obj obj && obj.data instanceof Current) {
        args = args.clone();
        for (int i = 0; i < args.length; i++) {
          if (args[i] instanceof Obj handle && handle.data instanceof Current current) args[i] = current.original;
          // EGL_NO_SURFACE and EGL_NO_CONTEXT have no underlying handle. Each API owns its sentinels.
          else if (args[i] == none(vm, KHRONOS + "egl/EGLSurface;")) args[i] = none(vm, "Landroid/opengl/EGLSurface;");
          else if (args[i] == none(vm, CONTEXT)) args[i] = none(vm, "Landroid/opengl/EGLContext;");
        }
        return egl.call(vm, name, type, args);
      }
      return vm.framework.graphics.legacyEgl.call(vm, name, type, args);
    }
    if (name.equals("equals")) return self == a[0] ? 1 : 0;
    if (name.equals("hashCode")) return System.identityHashCode(self);
    if (name.equals("<init>")) return null;
    if (!name.startsWith("gl")) return Platform.MISSING;
    SoftwareEgl display = vm.framework.graphics.egl.current() ? vm.framework.graphics.egl
        : vm.framework.graphics.legacyEgl.current() ? vm.framework.graphics.legacyEgl : null;
    if (display != null && (es2(name) || !(owner.startsWith(KHRONOS) || owner.startsWith("Landroid/opengl/GLES1")))) return display.gl(name, a);
    // What only OpenGL ES 1 has does nothing in an ES 2 context, and Android says so in the log.
    if (display != null) System.err.println("E/libEGL: called unimplemented OpenGL ES API: " + name);
    else if (TOLD.add(Thread.currentThread().getId()))
      System.err.println("E/libEGL: call to OpenGL ES API with no current context (logged once per thread): " + name);
    return switch (method.charAt(method.indexOf(')') + 1)) {
      case 'V', 'L', '[' -> null;
      case 'J' -> 0L;
      default -> 0;
    };
  }
}
