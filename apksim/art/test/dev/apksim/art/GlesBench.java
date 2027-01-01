package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.List;

/**
 * Milliseconds of OpenGL ES frames at a phone's size, in software and on the GPU, frame by frame in turn. A frame ends with the
 * picture in the window's pixels, as a swap gives it. Run by hand: GlesBench SECONDS. The last lines are a long run on the GPU, for its memory.
 */
public final class GlesBench {
  private static final String E = "Landroid/opengl/EGL";
  private static final int W = 822, H = 1782, NONE = 0x3038;

  private final Vm vm = new Vm(List.of(), "bench");
  private final SoftwareEgl egl = vm.framework.graphics.egl;
  private final Object display, surface, context;
  private final int program, at, uv, tint;

  private Object egl(String name, String type, Object... a) { return egl.call(vm, name, type == null ? "Z" : E + type, a); }
  private Object gl(String name, Object... a) {
    for (int i = 0; i < a.length; i++) if (a[i] instanceof Float f) a[i] = Float.floatToRawIntBits(f);
    return egl.gl(name, a);
  }

  private GlesBench(Gpu.Renderer r) {
    Gpu.choose(r);
    display = egl("eglGetDisplay", "Display;", 0);
    egl("eglInitialize", null, display, null, 0, null, 0);
    Object[] configs = new Object[1];
    egl("eglGetConfigs", null, display, configs, 0, 1, null, 0);
    surface = egl("eglCreatePbufferSurface", "Surface;", display, configs[0], new int[]{0x3057, W, 0x3056, H, NONE}, 0);
    context = egl("eglCreateContext", "Context;", display, configs[0], vm.framework.context.instance(E + "Context;"), new int[]{0x3098, 3, NONE}, 0);
    egl("eglMakeCurrent", null, display, surface, surface, context);
    if ((r != Gpu.Renderer.SOFTWARE) != (egl.currentContext().gpu != null)) throw new AssertionError("renderer: " + Gles.status());
    program = (int) gl("glCreateProgram");
    String[] text = {"attribute vec4 at; attribute vec2 uv; varying vec2 v; void main() { gl_Position = at; v = uv; }",
        "precision mediump float; varying vec2 v; uniform vec4 tint; uniform sampler2D tex; void main() { gl_FragColor = texture2D(tex, v) * tint; }"};
    for (int i = 0; i < 2; i++) {
      int s = (int) gl("glCreateShader", 0x8b31 - i);
      gl("glShaderSource", s, text[i]);
      gl("glCompileShader", s);
      gl("glAttachShader", program, s);
    }
    gl("glLinkProgram", program);
    gl("glUseProgram", program);
    at = (int) gl("glGetAttribLocation", program, "at");
    uv = (int) gl("glGetAttribLocation", program, "uv");
    tint = (int) gl("glGetUniformLocation", program, "tint");
    int[] id = new int[1];
    gl("glGenTextures", 1, id, 0);
    gl("glBindTexture", 0xde1, id[0]);
    gl("glTexParameteri", 0xde1, 0x2801, 0x2601);
    ByteBuffer pixels = ByteBuffer.allocateDirect(256 * 256 * 4).order(ByteOrder.nativeOrder());
    for (int i = 0; i < 65536; i++) pixels.putInt(i * 4, 0xff000000 | i * 2654435 >>> 8);
    gl("glTexImage2D", 0xde1, 0, 0x1908, 256, 256, 0, 0x1908, 0x1401, pixels);
    gl("glEnableVertexAttribArray", at);
    gl("glEnableVertexAttribArray", uv);
    gl("glBlendFunc", 1, 0x303);
  }

  private static final String[] SCENES = {"clear", "full-screen texture", "8 blended layers", "20000 small triangles", "300 draws"};

  private void quads(int across, int down) {
    ByteBuffer b = ByteBuffer.allocateDirect(across * down * 6 * 16).order(ByteOrder.nativeOrder());
    for (int y = 0; y < down; y++) for (int x = 0; x < across; x++) for (int k : new int[]{0, 1, 2, 2, 1, 3}) {
      float px = x + (k & 1), py = y + (k >> 1);
      b.putFloat(px * 2 / across - 1).putFloat(py * 2 / down - 1).putFloat(px / across).putFloat(py / down);
    }
    b.flip();
    gl("glVertexAttribPointer", at, 2, 0x1406, 0, 16, b);
    gl("glVertexAttribPointer", uv, 2, 0x1406, 0, 16, b.duplicate().order(ByteOrder.nativeOrder()).position(8).slice());
  }

  private double frame(String scene, int n) {
    egl("eglMakeCurrent", null, display, surface, surface, context);
    long start = System.nanoTime();
    gl("glViewport", 0, 0, W, H);
    gl("glClearColor", n % 7 / 7f, .3f, .5f, 1f);
    gl("glClear", 0x4100);
    gl("glUniform4f", tint, 1f, n % 5 / 5f, 1f, 1f);
    gl("glDisable", 0xbe2);
    switch (scene) {
      case "clear" -> {}
      case "full-screen texture" -> { quads(1, 1); gl("glDrawArrays", 4, 0, 6); }
      case "8 blended layers" -> {
        gl("glEnable", 0xbe2);
        gl("glUniform4f", tint, .3f, .3f, .2f, .3f);
        quads(1, 1);
        for (int i = 0; i < 8; i++) gl("glDrawArrays", 4, 0, 6);
      }
      case "20000 small triangles" -> { quads(100, 100); gl("glDrawArrays", 4, 0, 60000); }
      default -> { quads(10, 30); for (int i = 0; i < 300; i++) gl("glDrawArrays", 4, i * 6, 6); }
    }
    Gles.Context gpu = egl.currentContext().gpu;
    if (gpu != null) gpu.read((SoftwareEgl.Surface) ((Vm.Obj) surface).data);
    double ms = (System.nanoTime() - start) / 1e6;
    if ((int) gl("glGetError") != 0) throw new AssertionError(scene);
    egl("eglMakeCurrent", null, display, vm.framework.context.instance(E + "Surface;"), vm.framework.context.instance(E + "Surface;"),
        vm.framework.context.instance(E + "Context;"));
    return ms;
  }

  private int[] pixels() { return ((SoftwareEgl.Surface) ((Vm.Obj) surface).data).pixels; }

  private static long footprint() throws Exception {
    Process p = new ProcessBuilder("/usr/bin/footprint", String.valueOf(ProcessHandle.current().pid())).redirectErrorStream(true).start();
    String text = new String(p.getInputStream().readAllBytes());
    var m = java.util.regex.Pattern.compile("Footprint: ([0-9.]+) (KB|MB|GB)").matcher(text);
    return m.find() ? (long) (Double.parseDouble(m.group(1)) * (m.group(2).equals("GB") ? 1024 : 1)) : -1;
  }

  public static void main(String[] args) throws Exception {
    double seconds = args.length > 0 ? Double.parseDouble(args[0]) : 3;
    GlesBench soft = new GlesBench(Gpu.Renderer.SOFTWARE), hard = new GlesBench(Gpu.Renderer.AUTO);
    System.out.println(Gles.status());
    System.out.printf("%-24s %22s %22s  %s%n", "ms a frame, median (min)", "software", "GPU", "pixels more than 3 levels apart");
    for (String scene : SCENES) {
      double[][] ms = new double[2][4096];
      int n = 0;
      for (int i = 0; i < 3; i++) { soft.frame(scene, i); hard.frame(scene, i); }
      for (long end = System.nanoTime() + (long) (seconds * 1e9); n < 4096 && (n < 5 || System.nanoTime() < end); n++) {
        ms[0][n] = soft.frame(scene, n);
        ms[1][n] = hard.frame(scene, n);
      }
      int off = 0;
      for (int i = 0; i < W * H; i++) for (int s = 0; s < 32; s += 8)
        if (Math.abs((soft.pixels()[i] >>> s & 255) - (hard.pixels()[i] >>> s & 255)) > 3) { off++; break; }
      for (double[] m : ms) Arrays.sort(m, 0, n);
      System.out.printf("%-24s %13.2f (%6.2f) %13.2f (%6.2f)  %.3f%%  %d frames%n", scene, ms[0][n / 2], ms[0][0], ms[1][n / 2], ms[1][0], 100.0 * off / W / H, n);
    }
    for (int round = 0; round < 4; round++) {
      System.gc();
      System.out.println("footprint after " + round * 400 + " more GPU frames: " + footprint() + " MB");
      for (int i = 0; i < 400; i++) hard.frame("20000 small triangles", i);
    }
  }
}
