package dev.apksim.art;

import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.FutureTask;

/** A native GL mapping lives as long as its share group, including destroyed contexts still current. */
public final class EglMappingTest {
  private static final int ARRAY_BUFFER = 0x8892;
  private final Vm vm = new Vm(List.of(), "fixture");
  private final SoftwareEgl egl;
  private final String prefix;
  private final ArmMemory memory = new ArmMemory();
  private final Object display, none, noSurface;
  private Object config, surface;

  private EglMappingTest(boolean legacy) {
    egl = legacy ? vm.framework.graphics.legacyEgl : vm.framework.graphics.egl;
    prefix = legacy ? NoGpu.KHRONOS + "egl/EGL" : "Landroid/opengl/EGL";
    display = egl.call(vm, "eglGetDisplay", prefix + "Display;", new Object[]{0});
    none = vm.framework.context.instance(prefix + "Context;");
    noSurface = vm.framework.context.instance(prefix + "Surface;");
  }

  private void ok(String name, Object... args) {
    if ((int) egl.call(vm, name, "Z", args) != 1) throw new AssertionError(name);
  }

  private void initialize() {
    ok("eglInitialize", display, null, 0, null, 0);
    Object[] configs = new Object[1];
    ok("eglGetConfigs", display, configs, 0, 1, null, 0);
    config = configs[0];
    surface = egl.call(vm, "eglCreatePbufferSurface", prefix + "Surface;",
        new Object[]{display, config, new int[]{0x3057, 1, 0x3056, 1, 0x3038}, 0});
  }

  private Object context(Object share) {
    return egl.call(vm, "eglCreateContext", prefix + "Context;",
        new Object[]{display, config, share, new int[]{0x3098, 3, 0x3038}, 0});
  }

  private void bind(Object context) {
    Object s = context == none ? noSurface : surface;
    ok("eglMakeCurrent", display, s, s, context);
  }

  private long map(int id) {
    egl.gl("glBindBuffer", new Object[]{ARRAY_BUFFER, id});
    egl.gl("glBufferData", new Object[]{ARRAY_BUFFER, 32, null, 0x88e4});
    long address = (long) egl.gl("glMapBufferRange", new Object[]{ARRAY_BUFFER, 4, 8, 2, memory});
    memory.write(address, 1, id);
    return address;
  }

  private void released(long... addresses) {
    for (long address : addresses) if (memory.mapped(address)) throw new AssertionError("mapping survived teardown");
    if (memory.used() != 0) throw new AssertionError("guest memory still charged");
  }

  private static <T> T onWorker(Callable<T> action) throws Exception {
    var task = new FutureTask<>(action);
    Thread thread = new Thread(task, "apksim-egl-mapping-test");
    thread.start();
    thread.join();
    return task.get();
  }

  private void run() throws Exception {
    initialize();
    Object first = context(none), second = context(first);
    bind(first);
    long a = map(1), b = map(2);
    int[] generated = new int[1];
    egl.gl("glGenBuffers", new Object[]{1, generated, 0});
    if (generated[0] == 1 || generated[0] == 2) throw new AssertionError("mapped buffer name reused");
    ok("eglDestroyContext", display, first);
    bind(second);
    if (memory.read(a, 1) != 1 || memory.read(b, 1) != 2) throw new AssertionError("shared mapping lost");
    ok("eglReleaseThread");
    if (!memory.mapped(a)) throw new AssertionError("live unbound context lost its mapping");
    ok("eglDestroyContext", display, second);
    released(a, b);

    Object current = context(none);
    bind(current);
    a = map(3);
    onWorker(() -> {
      ok("eglDestroyContext", display, current);
      return null;
    });
    if (!memory.mapped(a)) throw new AssertionError("current context released early");
    bind(none);
    released(a);

    Object unbound = context(none);
    bind(unbound);
    a = map(4);
    bind(context(none));
    b = map(5);
    ok("eglInitialize", display, null, 0, null, 0);
    ok("eglTerminate", display);
    if (!memory.mapped(a)) throw new AssertionError("display still has a user");
    ok("eglTerminate", display);
    if (memory.mapped(a) || !memory.mapped(b)) throw new AssertionError("terminate released wrong mappings");
    initialize();
    bind(context(none)); // replaces the old generation's current context
    released(a, b);

    Object remote = context(none);
    bind(none);
    a = onWorker(() -> {
      bind(remote);
      return map(6); // the owning thread exits without calling eglReleaseThread
    });
    ok("eglDestroyContext", display, remote);
    released(a);

    var task = new FutureTask<>(() -> {
      Object dying = context(none);
      bind(dying);
      long address = map(7);
      ok("eglDestroyContext", display, dying);
      if (!memory.mapped(address)) throw new AssertionError("mapping released before worker exit");
      return address;
    });
    Thread worker = vm.threads.factory().newThread(task);
    worker.start();
    worker.join();
    released(task.get()); // no further EGL call to collect the dead thread's context

    bind(context(none));
    a = map(8);
    ok("eglTerminate", display);
    if (!memory.mapped(a)) throw new AssertionError("current mapping lost on terminate");
    ok("eglReleaseThread");
    released(a);
  }

  public static void main(String[] args) throws Exception {
    new EglMappingTest(false).run();
    new EglMappingTest(true).run();
    System.out.println("EGL mapping lifetime checks passed");
  }
}
