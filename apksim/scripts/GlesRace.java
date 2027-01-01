import dev.apksim.gl.Gl;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.util.concurrent.CyclicBarrier;

/** GlesRace ROUNDS: three threads whose contexts first clear at the same moment, on a new display each round (check-gles-race.sh). */
public class GlesRace {
  static MemorySegment ints(Arena a, int... v) {
    return a.allocateFrom(ValueLayout.JAVA_INT, v);
  }

  public static void main(String[] args) throws Exception {
    if (!Gl.on()) {
      System.err.println("no GLES library");
      System.exit(3);
    }
    for (int round = 0; round < Integer.parseInt(args[0]); round++) {
      CyclicBarrier ready = new CyclicBarrier(3);
      Thread[] threads = new Thread[3];
      MemorySegment[] display = new MemorySegment[1];
      for (int i = 0; i < threads.length; i++) {
        threads[i] = new Thread(() -> {
          try {
            clear(ready, display);
          } catch (Throwable t) {
            t.printStackTrace();
            Runtime.getRuntime().halt(4);
          }
        });
        threads[i].start();
      }
      for (Thread t : threads) t.join();
      Gl.call("eglTerminate", "IP", display[0]);
    }
  }

  private static void clear(CyclicBarrier ready, MemorySegment[] display) throws Exception {
    try (Arena a = Arena.ofConfined()) {
      MemorySegment none = MemorySegment.NULL;
      // EGL_PLATFORM_ANGLE_ANGLE, _TYPE_ANGLE: _TYPE_METAL_ANGLE
      MemorySegment d = (MemorySegment) Gl.call("eglGetPlatformDisplayEXT", "PIPP", 0x3202, none, ints(a, 0x3203, 0x3489, 0x3038));
      display[0] = d;
      MemorySegment v = ints(a, 0, 0), config = a.allocate(8);
      Gl.call("eglInitialize", "IPPP", d, v, v.asSlice(4));
      Gl.call("eglChooseConfig", "IPPPIP", d, ints(a, 0x3040, 4, 0x3033, 1, 0x3038), config, 1, v);  // ES2, pbuffers
      MemorySegment c = config.get(ValueLayout.ADDRESS, 0);
      MemorySegment context = (MemorySegment) Gl.call("eglCreateContext", "PPPPP", d, c, none, ints(a, 0x3098, 2, 0x3038));
      MemorySegment surface = (MemorySegment) Gl.call("eglCreatePbufferSurface", "PPPP", d, c, ints(a, 0x3057, 1, 0x3056, 1, 0x3038));
      if ((int) Gl.call("eglMakeCurrent", "IPPPP", d, surface, surface, context) == 0) throw new Error("eglMakeCurrent failed");
      ready.await();
      Gl.call("glClear", "VI", 0x4000);
      Gl.call("glFinish", "V");
      int error = (int) Gl.call("glGetError", "I");
      if (error != 0) throw new Error("GL error " + error);
      Gl.call("eglMakeCurrent", "IPPPP", d, none, none, none);
      Gl.call("eglDestroySurface", "IPP", d, surface);
      Gl.call("eglDestroyContext", "IPP", d, context);
    }
  }
}
