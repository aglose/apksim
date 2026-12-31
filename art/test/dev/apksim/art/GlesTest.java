package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Arrays;
import java.util.List;

/**
 * OpenGL ES on the GPU against the software contexts and against pixels worked out by hand. Without ANGLE's libraries only the way back to software is
 * checked, and the last line says so.
 */
public final class GlesTest {
  private static final String E = "Landroid/opengl/EGL";
  private static final int W = 64, H = 48, NONE = 0x3038;

  private final Vm vm = new Vm(List.of(), "gles");
  private final SoftwareEgl egl = vm.framework.graphics.egl;
  private final Object noContext = vm.framework.context.instance(E + "Context;"), noSurface = vm.framework.context.instance(E + "Surface;");
  private final Object display, config, surface;
  private Object context;

  private GlesTest(Gpu.Renderer renderer) {
    Gpu.choose(renderer);
    display = egl("eglGetDisplay", "Display;", 0);
    egl("eglInitialize", null, display, null, 0, null, 0);
    Object[] configs = new Object[1];
    egl("eglGetConfigs", null, display, configs, 0, 1, null, 0);
    config = configs[0];
    surface = egl("eglCreatePbufferSurface", "Surface;", display, config, new int[]{0x3057, W, 0x3056, H, NONE}, 0);
    context = context(noContext);
    bind(context);
  }

  private Object egl(String name, String type, Object... a) { return egl.call(vm, name, type == null ? "Z" : E + type, a); }
  private Object context(Object share) { return egl("eglCreateContext", "Context;", display, config, share, new int[]{0x3098, 3, NONE}, 0); }
  private void bind(Object c) {
    Object s = c == noContext ? noSurface : surface;
    check((int) egl("eglMakeCurrent", null, display, s, s, c) == 1, "eglMakeCurrent");
  }
  private Object gl(String name, Object... a) {
    for (int i = 0; i < a.length; i++) if (a[i] instanceof Float f) a[i] = Float.floatToRawIntBits(f);
    Object out = egl.gl(name, a);
    check(out != Platform.MISSING, "missing " + name);
    return out;
  }
  private boolean gpu() { return egl.currentContext().gpu != null; }
  private void close() {
    bind(noContext);
    egl("eglDestroyContext", null, display, context);
    egl("eglDestroySurface", null, display, surface);
    egl("eglTerminate", null, display);
  }

  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }
  private void clean(String where) { int code = (int) gl("glGetError"); check(code == 0, where + ": GL error 0x" + Integer.toHexString(code)); }

  private int program(String vertex, String fragment) {
    int p = (int) gl("glCreateProgram");
    int[] ok = new int[1];
    for (int type : new int[]{0x8b31, 0x8b30}) {
      int s = (int) gl("glCreateShader", type);
      gl("glShaderSource", s, type == 0x8b31 ? vertex : fragment);
      gl("glCompileShader", s);
      gl("glGetShaderiv", s, 0x8b81, ok, 0);
      check(ok[0] == 1, "compile: " + gl("glGetShaderInfoLog", s));
      gl("glAttachShader", p, s);
      gl("glDeleteShader", s);
    }
    gl("glLinkProgram", p);
    gl("glGetProgramiv", p, 0x8b82, ok, 0);
    check(ok[0] == 1, "link: " + gl("glGetProgramInfoLog", p));
    gl("glUseProgram", p);
    return p;
  }

  private static FloatBuffer floats(float... v) {
    FloatBuffer b = ByteBuffer.allocateDirect(v.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
    b.put(v).flip();
    return b;
  }

  /** RGBA bytes as ints, bottom row first. */
  private int[] pixels() {
    ByteBuffer out = ByteBuffer.allocateDirect(W * H * 4);
    gl("glReadPixels", 0, 0, W, H, 0x1908, 0x1401, out);
    int[] p = new int[W * H];
    out.asIntBuffer().get(p);
    return p;
  }

  private void is(int[] p, int x, int y, int rgba, int within, String what) {
    int have = p[y * W + x];
    for (int s = 0; s < 32; s += 8) check(Math.abs((have >>> s & 255) - (rgba >>> s & 255)) <= within,
        what + " at " + x + "," + y + ": " + Integer.toHexString(have) + " not " + Integer.toHexString(rgba));
  }

  /** The unit has a red and blue external texture and an empty 2D one, whose samples are black. A shader's preprocessor says which it samples. */
  private void declarations(int[] ids) {
    String on = "#extension GL_OES_EGL_image_external : enable /* for\n video */\nprecision mediump float; varying vec2 v;\n",
        main = "void main() { gl_FragColor = texture2D(tex, v); }";
    Object[][] all = {
        {"#ifdef GL_OES_EGL_image_external // use the extension\nuniform samplerExternalOES tex;\n#endif\n" + main, true},
        {"uniform samplerExternalOES /* video */ tex;\n" + main, true},
        {"#define SAMPLER samplerExternalOES\nuniform SAMPLER tex;\n" + main, true},
        {"#if 0\n#define SAMPLER samplerExternalOES\n#else\n#define SAMPLER sampler2D\n#endif\nuniform lowp SAMPLER tex;\n" + main, false},
        {"#ifdef USE_OES\nuniform samplerExternalOES tex;\n#else\nuniform sampler2D tex;\n#endif\n" + main, false},
        {"// uniform samplerExternalOES tex; " + "x".repeat(20_000) + "\nuniform sampler2D tex;\n" + main, false},
        {"// \ud83d\udcf7\ud83d\udcf7 camera\nuniform samplerExternalOES tex;\n" + main, true},
        {"/* licence\n*/ #extension GL_OES_EGL_image_external : require\nuniform samplerExternalOES tex;\n" + main, true},
        {"uniform samplerExternalOES tex[2];\nvoid main() { gl_FragColor = texture2D(tex[1], v) + texture2D(tex[0], v) * 0.0; }", true},
    };
    for (Object[] one : all) {
      String what = ((String) one[0]).lines().findFirst().get();
      int p = program(PLACED, on + one[0]), at = (int) gl("glGetAttribLocation", p, "at"), uv = (int) gl("glGetAttribLocation", p, "uv");
      int[] size = new int[1], type = new int[1];
      check(((String) gl("glGetActiveUniform", p, 0, size, 0, type, 0)).startsWith("tex") && type[0] == ((boolean) one[1] ? 0x8d66 : 0x8b5e),
          what + ": type " + Integer.toHexString(type[0]));
      if (what.contains("[2]")) gl("glUniform1i", gl("glGetUniformLocation", p, "tex[0]"), 1); // [1] stays at unit 0
      gl("glEnableVertexAttribArray", at);
      gl("glEnableVertexAttribArray", uv);
      gl("glVertexAttribPointer", at, 2, 0x1406, 0, 0, floats(-1, -1, 1, -1, -1, 1, 1, 1));
      gl("glVertexAttribPointer", uv, 2, 0x1406, 0, 0, floats(0, 0, 1, 0, 0, 1, 1, 1));
      gl("glClear", 0x4000);
      gl("glDrawArrays", 5, 0, 4);
      clean(what);
      is(pixels(), 9, 3, (boolean) one[1] ? 0xff0000ff : 0x000000ff, 0, what);
      gl("glDisableVertexAttribArray", at);
      gl("glDisableVertexAttribArray", uv);
      gl("glUseProgram", 0);
      gl("glDeleteProgram", p);
    }
  }

  /** A program that does not link leaves no error of the engine's own. */
  private void unlinked() {
    int p = (int) gl("glCreateProgram"), s = (int) gl("glCreateShader", 0x8b30);
    gl("glShaderSource", s, "#extension GL_OES_EGL_image_external : require\n" + PICTURE.replace("sampler2D", "samplerExternalOES"));
    gl("glCompileShader", s);
    gl("glAttachShader", p, s);
    gl("glLinkProgram", p); // no vertex shader
    clean("a failed link");
    gl("glDeleteProgram", p);
    gl("glDeleteShader", s);
  }

  /** The emulator's ANGLE loses what is drawn after an invalidation, and at each resolve. A small framebuffer keeps it by luck. */
  private void multisampled(int samples, boolean invalidate) {
    String what = samples + " samples, invalidated " + invalidate;
    int side = 600;
    int[] frames = new int[2], buffers = new int[2];
    gl("glGenFramebuffers", 2, frames, 0);
    gl("glGenRenderbuffers", 2, buffers, 0);
    for (int i = 1; i >= 0; i--) {
      gl("glBindFramebuffer", 0x8d40, frames[i]);
      gl("glBindRenderbuffer", 0x8d41, buffers[i]);
      gl("glRenderbufferStorageMultisample", 0x8d41, i == 0 ? samples : 0, 0x8058, side, side);
      gl("glFramebufferRenderbuffer", 0x8d40, 0x8ce0, 0x8d41, buffers[i]);
    }
    if (invalidate) gl("glInvalidateFramebuffer", 0x8d40, 1, new int[]{0x8ce0}, 0);
    gl("glClearColor", 1f, 0f, 0f, 1f);
    gl("glClear", 0x4000);
    for (int round = 0; round < 2; round++) {
      if (round == 1) { // the upper half is drawn over what was resolved
        gl("glEnable", 0xc11);
        gl("glScissor", 0, side / 2, side, side / 2);
        gl("glClearColor", 0f, 0f, 1f, 1f);
        gl("glClear", 0x4000);
        gl("glDisable", 0xc11);
      }
      gl("glBindFramebuffer", 0x8ca9, frames[1]);
      gl("glBlitFramebuffer", 0, 0, side, side, 0, 0, side, side, 0x4000, 0x2600);
      gl("glBindFramebuffer", 0x8d40, frames[1]);
      ByteBuffer out = ByteBuffer.allocateDirect(side * side * 4);
      gl("glReadPixels", 0, 0, side, side, 0x1908, 0x1401, out);
      for (int i = 0; i < side * side; i++) check(out.getInt(4 * i) == (round == 1 && i >= side * side / 2 ? 0x0000ffff : 0xff0000ff),
          what + ", resolve " + round + " at " + i + ": " + Integer.toHexString(out.getInt(4 * i)));
      gl("glBindFramebuffer", 0x8d40, frames[0]);
    }
    gl("glInvalidateFramebuffer", 0x8d40, 1, new int[]{0x1800}, 0);
    check((int) gl("glGetError") == 0x500, "an attachment of the window's in a framebuffer object");
    gl("glBindFramebuffer", 0x8d40, 0);
    gl("glScissor", 0, 0, W, H);
    gl("glDeleteFramebuffers", 2, frames, 0);
    gl("glDeleteRenderbuffers", 2, buffers, 0);
    clean(what);
  }

  private static final String FLAT = "attribute vec4 at; void main() { gl_Position = at; }",
      COLOR = "precision mediump float; uniform vec4 color; void main() { gl_FragColor = color; }",
      PLACED = "attribute vec4 at; attribute vec2 uv; varying vec2 v; void main() { gl_Position = at; v = uv; }",
      PICTURE = "precision mediump float; varying vec2 v; uniform sampler2D tex; void main() { gl_FragColor = texture2D(tex, v); }";

  // ---- scenes that both renderers can draw ----

  private int[] scene(String name) {
    gl("glViewport", 0, 0, W, H);
    gl("glClearColor", .2f, .4f, .6f, 1f);
    gl("glClearDepthf", 1f);
    if (!name.equals("corners")) gl("glClear", 0x4500); // a new surface is transparent black without it
    switch (name) {
      case "clear" -> {
        gl("glEnable", 0xc11);
        gl("glScissor", 10, 5, 20, 30);
        gl("glColorMask", 1, 0, 1, 1);
        gl("glClearColor", 1f, 1f, 0f, .5f);
        gl("glClear", 0x4000);
      }
      case "corners" -> {
        gl("glEnable", 0xc11);
        for (int i = 0; i < 4; i++) {
          gl("glScissor", i % 2 * W / 2, i / 2 * H / 2, W / 2, H / 2);
          gl("glClearColor", i == 0 ? 1f : 0f, i == 1 ? 1f : 0f, i == 2 ? 1f : 0f, 1f);
          gl("glClear", 0x4000);
        }
      }
      case "triangle", "indices", "blend", "stencil", "cull" -> {
        int p = program(FLAT, COLOR);
        int at = (int) gl("glGetAttribLocation", p, "at"), color = (int) gl("glGetUniformLocation", p, "color");
        gl("glEnableVertexAttribArray", at);
        gl("glVertexAttribPointer", at, 2, 0x1406, 0, 0, floats(-.8f, -.8f, .8f, -.8f, 0f, .8f, .9f, .9f, -.9f, .9f));
        gl("glUniform4f", color, 1f, .5f, 0f, .5f);
        if (name.equals("blend")) { gl("glEnable", 0xbe2); gl("glBlendFunc", 0x302, 0x303); }
        if (name.equals("cull")) { gl("glEnable", 0xb44); gl("glCullFace", 0x405); }
        if (name.equals("stencil")) {
          gl("glEnable", 0xb90);
          gl("glStencilFunc", 0x207, 3, 255);
          gl("glStencilOp", 0x1e00, 0x1e00, 0x1e01);
          gl("glDrawArrays", 4, 0, 3);
          gl("glStencilFunc", 0x205, 3, 255);
          gl("glUniform4f", color, 0f, 1f, 0f, 1f);
          gl("glDrawElements", 5, 4, 0x1401, ByteBuffer.allocateDirect(4).put(new byte[]{0, 1, 4, 3}).flip());
        } else if (name.equals("indices")) {
          int[] id = new int[1];
          gl("glGenBuffers", 1, id, 0);
          gl("glBindBuffer", 0x8893, id[0]);
          gl("glBufferData", 0x8893, 12, ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder()).putShort((short) 9).putShort((short) 9)
              .putShort((short) 0).putShort((short) 1).putShort((short) 3).flip().limit(12), 0x88e4);
          gl("glDrawElements", 4, 3, 0x1403, 4); // client vertices with indices in a buffer
        } else {
          gl("glDrawArrays", 4, 0, 3);
          if (name.equals("cull")) gl("glDrawElements", 4, 3, 0x1401, ByteBuffer.allocateDirect(3).put(new byte[]{0, 4, 3}).flip());
        }
      }
      case "texture", "interleaved", "depth" -> {
        int p = program(PLACED, PICTURE);
        int[] ids = new int[2];
        gl("glGenTextures", 1, ids, 0);
        gl("glBindTexture", 0xde1, ids[0]);
        gl("glTexParameteri", 0xde1, 0x2801, 0x2600);
        gl("glTexParameteri", 0xde1, 0x2800, 0x2600);
        gl("glPixelStorei", 0xcf5, 1);
        gl("glTexImage2D", 0xde1, 0, 0x1907, 3, 2, 0, 0x1907, 0x1401, ByteBuffer.wrap(new byte[]{-1, 0, 0, 0, -1, 0, 0, 0, -1, -1, -1, 0, 0, -1, -1, -1, 0, -1}));
        gl("glGenBuffers", 1, ids, 1);
        gl("glBindBuffer", 0x8892, ids[1]);
        float z = .5f;
        FloatBuffer vertices = floats(-.7f, -.7f, z, 0, 0, .7f, -.7f, z, 1, 0, -.7f, .7f, z, 0, 1, .7f, .7f, z, 1, 1);
        gl("glBufferData", 0x8892, 80, vertices, 0x88e4);
        int at = (int) gl("glGetAttribLocation", p, "at"), uv = (int) gl("glGetAttribLocation", p, "uv");
        gl("glEnableVertexAttribArray", at);
        gl("glEnableVertexAttribArray", uv);
        if (name.equals("interleaved")) {
          gl("glBindBuffer", 0x8892, 0);
          // Set both pointers while only one vertex is present, then refill the same allocation.
          float[] all = new float[vertices.remaining()];
          vertices.duplicate().get(all);
          vertices.limit(5);
          gl("glVertexAttribPointer", at, 3, 0x1406, 0, 20, vertices.position(0));
          gl("glVertexAttribPointer", uv, 2, 0x1406, 0, 20, vertices.position(3));
          vertices.clear().put(all).flip();
          vertices.position(vertices.limit());
        } else {
          gl("glVertexAttribPointer", at, 3, 0x1406, 0, 20, 0);
          gl("glVertexAttribPointer", uv, 2, 0x1406, 0, 20, 12);
        }
        gl("glUniform1i", gl("glGetUniformLocation", p, "tex"), 0);
        if (name.equals("depth")) {
          gl("glEnable", 0xb71);
          gl("glDrawArrays", 5, 0, 4);
          gl("glBindBuffer", 0x8892, 0);
          gl("glVertexAttribPointer", at, 3, 0x1406, 0, 0, floats(-1, -1, .9f, 1, -1, .9f, -1, .2f, 0f, 1, 1, 0f));
          gl("glDisableVertexAttribArray", uv);
        }
        gl("glDrawArrays", 5, 0, 4);
      }
      default -> throw new AssertionError(name);
    }
    clean(name);
    return pixels();
  }

  private static int[] scene(Gpu.Renderer r, String name) {
    GlesTest t = new GlesTest(r);
    check(t.gpu() == (r != Gpu.Renderer.SOFTWARE), "renderer of the context");
    try {
      int[] p = t.scene(name);
      if (t.gpu()) { // what a swap would show has the top row first, as ARGB
        SoftwareEgl.Surface s = (SoftwareEgl.Surface) ((Vm.Obj) t.surface).data;
        check(t.egl.currentContext().gpu.read(s), "read");
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++)
          check(s.pixels[(H - 1 - y) * W + x] == Integer.rotateRight(p[y * W + x], 8), name + ": the swap's pixel at " + x + "," + y
              + " " + Integer.toHexString(s.pixels[(H - 1 - y) * W + x]) + " for " + Integer.toHexString(p[y * W + x]));
      }
      return p;
    } finally { t.close(); }
  }

  private static void compare(String name) {
    int[] soft = scene(Gpu.Renderer.SOFTWARE, name), hard = scene(Gpu.Renderer.AUTO, name);
    int off = 0;
    for (int i = 0; i < soft.length; i++) for (int s = 0; s < 32; s += 8)
      if (Math.abs((soft[i] >>> s & 255) - (hard[i] >>> s & 255)) > 2) { off++; break; }
    System.out.printf("%-10s %d of %d pixels differ%n", name, off, soft.length);
    if (off > 60) for (int[] p : new int[][]{soft, hard}) for (int y : new int[]{H - 3, 3}) System.out.println("  " + Integer.toHexString(p[y * W + 3]) + " " + Integer.toHexString(p[y * W + W - 3]));
    check(off <= 60, name + ": " + off + " pixels differ"); // edges
    check(Arrays.stream(hard).distinct().count() > 1, name + " is empty");
  }

  // ---- what only the GPU has ----

  private void more() {
    String renderer = (String) gl("glGetString", 0x1f01);
    check(renderer.contains("Metal"), renderer);
    int[] n = new int[1];
    gl("glGetIntegerv", 0x821d, n, 0);
    StringBuilder all = new StringBuilder();
    for (int i = 0; i < n[0]; i++) all.append(i == 0 ? "" : " ").append(gl("glGetStringi", 0x1f03, i));
    check(all.toString().equals(gl("glGetString", 0x1f03)), "extensions");
    int[] box = {-1, -1, -1, -1, -1, -1};
    for (int i = 0; i < 2; i++) { // the second from the remembered count
      gl("glGetIntegerv", 0xba2, box, 1);
      check(Arrays.equals(box, new int[]{-1, 0, 0, W, H, -1}), "viewport " + Arrays.toString(box));
    }
    float[] color = new float[4];
    gl("glClearColor", .25f, .5f, .75f, 1f);
    gl("glGetFloatv", 0xc22, color, 0);
    check(Arrays.equals(color, new float[]{.25f, .5f, .75f, 1f}), Arrays.toString(color));
    boolean[] mask = new boolean[4];
    gl("glColorMask", 1, 0, 1, 0);
    gl("glGetBooleanv", 0xc23, mask, 0);
    check(Arrays.equals(mask, new boolean[]{true, false, true, false}), "mask");
    gl("glColorMask", 1, 1, 1, 1);
    try {
      gl("glGenTextures", 4, new int[4], 1);
      throw new AssertionError("a short array was taken");
    } catch (Vm.Thrown e) { check(e.value instanceof IllegalArgumentException, "short array: " + e.value); }
    clean("queries");

    // ES 3.0: a uniform block, instances from client memory, and a vertex array object.
    int p = program("#version 300 es\nlayout(location=0) in vec2 at; layout(location=1) in float shift; layout(location=2) in ivec2 whole; flat out int k;\n"
        + "void main() { k = whole.x + whole.y; gl_Position = vec4(at.x * .5 + shift, at.y, 0, 1); }",
        "#version 300 es\nprecision mediump float; flat in int k; layout(std140) uniform Colors { vec4 c[2]; }; out vec4 o; void main() { o = c[k]; }");
    gl("glGetProgramiv", p, 0x8b87, n, 0);
    int[] index = new int[1], size = new int[1], type = new int[1];
    gl("glGetUniformIndices", p, new String[]{"Colors.c"}, index, 0);
    int block = (int) gl("glGetUniformBlockIndex", p, "Colors");
    check(gl("glGetActiveUniformBlockName", p, block).equals("Colors"), "block name");
    ByteBuffer blockName = ByteBuffer.allocateDirect(16).position(2);
    var length = java.nio.IntBuffer.allocate(1);
    gl("glGetActiveUniformBlockName", p, block, length, blockName);
    check(length.get(0) == 6 && blockName.get(2) == 'C' && blockName.get(7) == 's' && blockName.get(8) == 0, "block name buffers");
    gl("glGetActiveUniformBlockiv", p, block, 0x8a40, size, 0);
    check(size[0] == 32, "block size " + size[0]);
    check("at".equals(gl("glGetActiveAttrib", p, 0, size, 0, type, 0)) || type[0] != 0, "attribute");
    int[] buffer = new int[1];
    gl("glGenBuffers", 1, buffer, 0);
    gl("glBindBuffer", 0x8a11, buffer[0]);
    gl("glBufferData", 0x8a11, 32, null, 0x88e4);
    ByteBuffer mapped = (ByteBuffer) gl("glMapBufferRange", 0x8a11, 0, 32, 2 | 8);
    for (float f : new float[]{1, 0, 0, 1, 0, 1, 0, 1}) mapped.putFloat(f);
    check(gl("glGetBufferPointerv", 0x8a11, 0x88bd) == mapped, "mapped pointer");
    check((int) gl("glUnmapBuffer", 0x8a11) == 1, "unmap");
    gl("glBindBufferBase", 0x8a11, 0, buffer[0]);
    gl("glUniformBlockBinding", p, block, 0);
    for (int i = 0; i < 3; i++) gl("glEnableVertexAttribArray", i);
    gl("glVertexAttribPointer", 0, 2, 0x1406, 0, 0, floats(-1, -1, 1, -1, -1, 1, 1, 1));
    gl("glVertexAttribPointer", 1, 1, 0x1406, 0, 0, floats(-.5f, .5f));
    gl("glVertexAttribIPointer", 2, 2, 0x1400, 2, ByteBuffer.wrap(new byte[]{0, 0, 3, -2}));
    gl("glVertexAttribDivisor", 1, 1);
    gl("glVertexAttribDivisor", 2, 1);
    gl("glDrawArraysInstanced", 5, 0, 4, 2);
    clean("instances");
    int[] px = pixels();
    is(px, 5, 20, 0xff0000ff, 0, "first instance");
    is(px, 60, 20, 0x00ff00ff, 0, "second instance");
    gl("glVertexAttribDivisor", 1, 0);
    gl("glVertexAttribDivisor", 2, 0);
    gl("glDisableVertexAttribArray", 1);
    gl("glDisableVertexAttribArray", 2);
    gl("glDisableVertexAttribArray", 0);

    // Many targets, a blit of multisampled color, a float target and pixel buffers.
    int[] frames = new int[2], images = new int[3];
    gl("glGenFramebuffers", 2, frames, 0);
    gl("glGenRenderbuffers", 3, images, 0);
    gl("glBindFramebuffer", 0x8d40, frames[0]);
    gl("glBindRenderbuffer", 0x8d41, images[0]);
    gl("glRenderbufferStorageMultisample", 0x8d41, 4, 0x8058, W, H);
    gl("glFramebufferRenderbuffer", 0x8d40, 0x8ce0, 0x8d41, images[0]);
    check((int) gl("glCheckFramebufferStatus", 0x8d40) == 0x8cd5, "framebuffer");
    gl("glClearBufferfv", 0x1800, 0, new float[]{0, 0, 1, 1}, 0);
    gl("glBindFramebuffer", 0x8ca9, 0);
    gl("glBlitFramebuffer", 0, 0, W, H, 0, 0, W, H, 0x4000, 0x2600);
    gl("glBindFramebuffer", 0x8d40, 0);
    clean("blit");
    is(pixels(), 9, 9, 0x0000ffff, 0, "blit");
    gl("glBindBuffer", 0x88eb, buffer[0]);
    gl("glBufferData", 0x88eb, W * H * 4, null, 0x88e1);
    gl("glReadPixels", 0, 0, W, H, 0x1908, 0x1401, 0);
    long sync = (long) gl("glFenceSync", 0x9117, 0);
    int waited = (int) gl("glClientWaitSync", sync, 1, 1_000_000_000L);
    check(waited == 0x911a || waited == 0x911c, "fence " + Integer.toHexString(waited));
    gl("glDeleteSync", sync);
    check((int) gl("glIsSync", sync) == 0 && (int) gl("glClientWaitSync", sync, 0, 0L) == 0x911d && (int) gl("glGetError") == 0x501, "deleted fence");
    ByteBuffer read = (ByteBuffer) gl("glMapBufferRange", 0x88eb, 0, 64, 1);
    check(read.getInt(0) == 0xffff0000, "pixel buffer " + Integer.toHexString(read.getInt(0)));
    gl("glUnmapBuffer", 0x88eb);
    gl("glBindBuffer", 0x88eb, 0);
    clean("pixel buffer");

    // A read with a row length leaves the rest of the memory alone.
    byte[] wide = new byte[4 * 4 * 2];
    Arrays.fill(wide, (byte) 7);
    gl("glPixelStorei", 0xd02, 4);
    gl("glReadPixels", 0, 0, 2, 2, 0x1908, 0x1401, ByteBuffer.wrap(wide));
    gl("glPixelStorei", 0xd02, 0);
    check(wide[2] == -1 && wide[8] == 7 && wide[15] == 7 && wide[18] == -1 && wide[24] == 7, "row length " + Arrays.toString(wide));

    // An external texture has its producer's top row first. The 2D texture of its unit stays bound.
    int[] ids = new int[2];
    gl("glGenTextures", 2, ids, 0);
    gl("glBindTexture", 0xde1, ids[1]);
    egl.currentContext().target().external(ids[0], new Textures.Frame(1, 2, new int[]{0xffff0000, 0xff0000ff}, 0));
    for (boolean es3 : new boolean[]{false, true}) {
      p = es3 ? program("#version 300 es\nin vec4 at; in vec2 uv; out vec2 v; void main() { gl_Position = at; v = uv; }",
          "#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\nprecision mediump float; in vec2 v; out vec4 o; uniform samplerExternalOES tex; void main() { o = texture(tex, v); }")
          : program(PLACED, "#extension GL_OES_EGL_image_external : require\n" + PICTURE.replace("sampler2D", "samplerExternalOES"));
      check(gl("glGetActiveUniform", p, 0, size, 0, type, 0).equals("tex") && type[0] == 0x8d66, "external type " + Integer.toHexString(type[0]));
      int at = (int) gl("glGetAttribLocation", p, "at"), uv = (int) gl("glGetAttribLocation", p, "uv");
      gl("glEnableVertexAttribArray", at);
      gl("glEnableVertexAttribArray", uv);
      gl("glVertexAttribPointer", at, 2, 0x1406, 0, 0, floats(-1, -1, 1, -1, -1, 1, 1, 1));
      gl("glVertexAttribPointer", uv, 2, 0x1406, 0, 0, floats(0, 0, 1, 0, 0, 1, 1, 1));
      gl("glClear", 0x4000);
      gl("glDrawArrays", 5, 0, 4);
      clean("external");
      px = pixels();
      is(px, 9, 3, 0xff0000ff, 0, "producer's top row");
      is(px, 9, H - 3, 0x0000ffff, 0, "producer's last row");
      gl("glGetIntegerv", 0x8069, n, 0);
      check(n[0] == ids[1], "2D binding " + n[0]);
      gl("glGetIntegerv", 0x8d67, n, 0);
      check(n[0] == ids[0], "external binding " + n[0]);
      gl("glDisableVertexAttribArray", at);
      gl("glDisableVertexAttribArray", uv);
    }

    declarations(ids);
    unlinked();
    for (int samples : new int[]{0, 4}) for (boolean invalidate : new boolean[]{false, true}) multisampled(samples, invalidate);

    // An enabled array without a source, an index beyond the buffer: no memory of the process is read.
    p = program(FLAT, COLOR);
    gl("glEnableVertexAttribArray", 0);
    int[] vao = new int[1];
    gl("glGenVertexArrays", 1, vao, 0);
    gl("glBindVertexArray", vao[0]);
    gl("glEnableVertexAttribArray", 0);
    gl("glDrawArrays", 4, 0, 3);
    gl("glBindBuffer", 0x8893, buffer[0]);
    gl("glDrawElements", 4, 3, 0x1405, 1 << 20);
    gl("glGetError");
    gl("glBindVertexArray", 0);

    // Two contexts of a group, on two threads.
    Object second = context(context);
    int[] shared = new int[1];
    gl("glGenTextures", 1, shared, 0);
    gl("glBindTexture", 0xde1, shared[0]);
    gl("glFinish");
    Throwable[] failure = new Throwable[1];
    Thread other = new Thread(() -> {
      try {
        Object s = egl("eglCreatePbufferSurface", "Surface;", display, config, new int[]{0x3057, 8, 0x3056, 8, NONE}, 0);
        check((int) egl("eglMakeCurrent", null, display, s, s, second) == 1, "second thread");
        check((int) gl("glIsTexture", shared[0]) == 1, "shared texture");
        for (int i = 0; i < 200; i++) { gl("glClearColor", i / 200f, 0f, 0f, 1f); gl("glClear", 0x4000); gl("glFlush"); }
        clean("second thread");
        egl("eglReleaseThread", null);
        egl("eglDestroySurface", null, display, s);
      } catch (Throwable e) { failure[0] = e; }
    }, "apksim-gles-test");
    other.start();
    for (int i = 0; i < 200; i++) { gl("glClear", 0x4100); gl("glFlush"); }
    try { other.join(); } catch (InterruptedException e) { throw new AssertionError(e); }
    if (failure[0] != null) throw new AssertionError(failure[0]);
    egl("eglDestroyContext", null, display, second);
    clean("two threads");
  }

  /** What a swap gives the window, and a context after the GPU went away. */
  private static void lost(String fault) {
    System.setProperty("apksim.art.glesFail", fault);
    GlesTest t = new GlesTest(Gpu.Renderer.AUTO);
    check(!t.gpu(), "a context on the GPU in spite of " + fault);
    t.gl("glClearColor", 1f, 0f, 0f, 1f);
    t.gl("glClear", 0x4000);
    t.is(t.pixels(), 1, 1, 0xff0000ff, 0, fault);
    check(t.gl("glGetString", 0x1f01).equals("apksim software"), "renderer string");
    t.close();
    System.clearProperty("apksim.art.glesFail");
    // Not because there was no library to begin with.
    check(Gles.status().contains(fault.equals("open") ? "glesFail" : fault.equals("context") ? "context" : "refused_a_" + fault), "fallback for another reason: " + Gles.status());
    System.out.println("fallback after " + fault + ": " + Gles.status());
  }

  /** The GPU goes away between two frames of a window: the swap says so, and a new context draws in software. */
  private static void lostAtSwap() {
    GlesTest t = new GlesTest(Gpu.Renderer.AUTO);
    if (!t.gpu()) { System.out.println("skipped the lost GPU: " + Gles.status()); t.close(); return; }
    java.awt.image.BufferedImage[] shown = new java.awt.image.BufferedImage[1];
    int[] posts = new int[1];
    Vm.Obj holder = new Vm.Obj(GuestSurface.SURFACE);
    holder.data = new GuestSurface(t.vm, W, H, image -> { shown[0] = image; posts[0]++; });
    Object window = t.egl("eglCreateWindowSurface", "Surface;", t.display, t.config, holder, new int[]{NONE}, 0);
    check((int) t.egl("eglMakeCurrent", null, t.display, window, window, t.context) == 1, "window is current");
    t.gl("glClearColor", 0f, 1f, 0f, 1f);
    t.gl("glClear", 0x4000);
    check((int) t.egl("eglSwapBuffers", null, t.display, window) == 1 && posts[0] == 1, "a swap before the fault");
    check(shown[0].getRGB(1, 1) == 0xff00ff00, "the window's picture");
    System.setProperty("apksim.art.glesFail", "lost");
    t.gl("glClear", 0x4000);
    check((int) t.egl("eglSwapBuffers", null, t.display, window) == 0, "a swap without a GPU");
    check((int) t.egl.call(t.vm, "eglGetError", "I", new Object[0]) == 0x300e, "not EGL_CONTEXT_LOST");
    check(posts[0] == 1, "a lost frame was shown");
    Object lost = t.context;
    t.context = t.context(t.noContext);
    check((int) t.egl("eglMakeCurrent", null, t.display, window, window, t.context) == 1, "the same window with a new context");
    check(!t.gpu(), "the new context is on the lost GPU");
    t.gl("glClearColor", 1f, 0f, 0f, 1f);
    t.gl("glClear", 0x4000);
    check((int) t.egl("eglSwapBuffers", null, t.display, window) == 1 && posts[0] == 2, "a swap in software");
    check(shown[0].getRGB(1, 1) == 0xffff0000, "the picture in software: " + Integer.toHexString(shown[0].getRGB(1, 1)));
    t.bind(t.noContext);
    t.egl("eglDestroySurface", null, t.display, window);
    t.egl("eglDestroyContext", null, t.display, lost);
    t.close();
    System.clearProperty("apksim.art.glesFail");
    System.out.println("fallback after lost: " + Gles.status());
  }

  /** Flutter draws on the GPU only when asked, and never without an EGL display. */
  private static void flutter() {
    String software = "--enable-software-rendering";
    Vm vm = new Vm(List.of(), "flutter");
    for (Gpu.Renderer r : Gpu.Renderer.values()) for (boolean gles : new boolean[]{true, false}) {
      Gpu.renderer(r);
      vm.framework.graphics.gles = gles;
      Object[] words = SoftwareEngines.words("Lio/flutter/embedding/engine/FlutterJNI;", "nativeInit(Landroid/content/Context;[Ljava/lang/String;)V",
          new Object[]{null, new String[]{"--enable-impeller=true", "--other"}}, vm);
      List<Object> out = Arrays.asList((Object[]) words[1]);
      boolean gpu = r == Gpu.Renderer.METAL && gles && Gles.get() != null;
      check(out.contains("--other") && out.contains("--enable-impeller=false") && !out.contains("--enable-impeller=true"), "Flutter's switches: " + out);
      check(out.contains(software) != gpu, r + (gles ? "" : ", no display") + ": " + out);
    }
  }

  private void virtualWorker() throws Exception {
    if (!gpu()) return;
    bind(noContext);
    var task = new java.util.concurrent.FutureTask<Void>(() -> {
      check(ArmLooper.clock(3) >= 0, "virtual CPU clock");
      check((int) egl("eglMakeCurrent", null, display, surface, surface, context) == 0, "GPU on a carrier");
      check((int) egl("eglGetError", null) == 0x3002, "EGL_BAD_ACCESS");
      Object software = context(noContext);
      bind(software);
      check(!gpu(), "software on a virtual worker");
      bind(noContext);
      egl("eglDestroyContext", null, display, software);
      return null;
    });
    Thread.class.getMethod("startVirtualThread", Runnable.class).invoke(null, task);
    task.get(5, java.util.concurrent.TimeUnit.SECONDS);
    bind(context);
    check(gpu() && Gles.get() != null, "GPU still available on the platform thread");
  }

  public static void main(String[] args) throws Exception {
    // Simulate ANGLE holding its initialization lock as the main thread answers "renderer".
    var status = new java.util.concurrent.FutureTask<>(Gpu::status);
    synchronized (Gles.class) {
      new Thread(status, "apksim-renderer-query").start();
      check(status.get(2, java.util.concurrent.TimeUnit.SECONDS).contains("gles="), "renderer while initializing");
    }
    if (args.length > 0) { // in a process of its own: a failure stays
      if (args[0].equals("lost")) lostAtSwap(); else lost(args[0]);
      System.out.println("GlesTest OK (software after " + args[0] + ")");
      return;
    }
    if (Gles.library() == null) {
      check(!Boolean.getBoolean("gles.required"), "ANGLE libraries required for this Metal run");
      flutter();
      System.out.println("GlesTest skipped (no ANGLE libraries)");
      return;
    }
    for (String s : new String[]{"clear", "corners", "triangle", "indices", "blend", "stencil", "cull", "texture", "interleaved", "depth"}) compare(s);
    GlesTest t = new GlesTest(Gpu.Renderer.AUTO);
    t.virtualWorker();
    t.more();
    t.close();
    flutter();
    lost("context");
    System.out.println("GlesTest OK");
  }
}
