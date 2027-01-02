package dev.apksim.art;

import dev.apksim.WebpRegion;
import java.awt.image.BufferedImage;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Base64;

/** Pixel and timing checks against real APK bytecode using the framework clock. */
public final class GraphicsTest {
  private static long millis;

  private static Framework launch(String name) throws Exception {
    String fixture = name + "-fixture";
    var apk = Apk.read(Path.of("testapks", fixture, fixture + ".apk"));
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    Framework app = vm.framework;
    app.manifest = manifest;
    millis = 0;
    app.clock = () -> millis;
    app.application(manifest.application());
    app.launch(manifest.activity(null));
    return app;
  }

  private static void check(boolean result, String message) {
    if (!result) throw new AssertionError(message);
  }

  private static void pixel(BufferedImage image, int x, int y, int expected) {
    int actual = image.getRGB(x, y);
    if (actual != expected) throw new AssertionError(x + "," + y + " expected " +
        Integer.toHexString(expected) + ", got " + Integer.toHexString(actual));
  }

  private static BufferedImage open(Framework app, String address) throws Exception {
    String result = app.command("open " + address);
    check(result.equals("ok"), result);
    app.tick();
    return app.render();
  }

  /** A strict shader subset. Test status, actual covered pixels, clipping and state, not just a nonzero program. */
  private static void triangles(SoftwareEgl egl) {
    class Gl {
      Object call(String name, Object... args) {
        Object result = egl.gl(name, args);
        check(result != Platform.MISSING, name);
        return result;
      }
      int compile(int type, String source, boolean accepted) {
        int shader = (int) call("glCreateShader", type);
        call("glShaderSource", shader, source);
        call("glCompileShader", shader);
        int[] status = {-1, -1};
        call("glGetShaderiv", shader, 0x8b81, status, 1);
        String log = (String) call("glGetShaderInfoLog", shader);
        check(status[0] == -1 && status[1] == (accepted ? 1 : 0) && log.isEmpty() == accepted, source + " gave " + log);
        return shader;
      }
      void linked(int program, boolean expected) {
        call("glLinkProgram", program);
        var status = java.nio.IntBuffer.allocate(2).position(1);
        call("glGetProgramiv", program, 0x8b82, status);
        check(status.position() == 1 && status.get(1) == (expected ? 1 : 0), "link status");
        check(((String) call("glGetProgramInfoLog", program)).isEmpty() == expected, "link log");
      }
      int rgba(int x, int y) {
        var pixel = java.nio.ByteBuffer.allocateDirect(4);
        call("glReadPixels", x, y, 1, 1, 0x1908, 0x1401, pixel);
        return pixel.getInt(0);
      }
    }
    Gl gl = new Gl();
    int one = Float.floatToRawIntBits(1f);
    gl.call("glDisable", 0xb71);
    gl.call("glColorMask", 1, 1, 1, 1);
    gl.call("glClearColor", 0, 0, one, one);
    gl.call("glClear", 0x4000);
    int vs = gl.compile(0x8b31, "attribute vec2 point; /* split tokens */ void main(void){gl_Position=vec4(point,0.,1.);}", true);
    int fs = gl.compile(0x8b30, "precision mediump float; uniform vec4 tint; void main(){gl_FragColor=tint;}", true);
    int bad = gl.compile(0x8b30, "precision lowp float;void main(){gl_FragColor=vec4(1.); discard;}", false);
    gl.compile(0x8b31, "attribute vec2 p;void main(){gl_Position=vec4(p * 2., 0., 1.);}", false);
    int program = (int) gl.call("glCreateProgram");
    gl.call("glAttachShader", program, vs);
    gl.call("glAttachShader", program, bad);
    gl.linked(program, false);
    gl.call("glDetachShader", program, bad);
    gl.call("glDeleteShader", bad);
    gl.call("glAttachShader", program, fs);
    gl.call("glBindAttribLocation", program, 3, "point");
    gl.linked(program, true);
    gl.call("glUseProgram", program);
    check((int) gl.call("glGetAttribLocation", program, "point") == 3, "bound location");
    int[] attribute = new int[3];
    check("point".equals(gl.call("glGetActiveAttrib", program, 0, attribute, 0, attribute, 1))
        && attribute[0] == 1 && attribute[1] == 0x8b50, "active index independent of bound location");
    check((int) gl.call("glGetUniformLocation", program, "missing") == -1, "missing uniform");
    int uniform = (int) gl.call("glGetUniformLocation", program, "tint");
    gl.call("glUniform4f", uniform, one, 0, 0, one);
    var array = java.nio.FloatBuffer.wrap(new float[]{9, -1, -1, 9, 1, -1, 9, -1, 1}).position(1);
    gl.call("glVertexAttribPointer", 3, 2, 0x1406, 0, 12, array);
    gl.call("glEnableVertexAttribArray", 3);
    gl.call("glDrawArrays", 4, 0, 3);
    check(array.position() == 1 && gl.rgba(0, 0) == 0xff0000ff && gl.rgba(2, 1) == 0x0000ffff, "pbuffer triangle");
    gl.call("glDrawArrays", 4, 1, 3);
    check((int) gl.call("glGetError") == 0x502, "vertex bounds");
    gl.call("glDeleteShader", fs);
    gl.call("glDetachShader", program, fs);
    check((int) gl.call("glIsShader", fs) == 0, "deferred shader deletion");
    int constant = gl.compile(0x8b30, "precision highp float;void main(){gl_FragColor=vec4(.0,1.0,0.0,1e0);}", true);
    gl.call("glAttachShader", program, constant);
    gl.linked(program, true);
    // The client memory can change after glVertexAttribPointer and both windings draw.
    array.put(4, -1f).put(5, 3f).put(7, 3f).put(8, -1f);
    gl.call("glColorMask", 0, 1, 0, 1);
    gl.call("glEnable", 0xc11);
    gl.call("glScissor", 2, 1, 1, 1);
    gl.call("glDrawArrays", 4, 0, 3);
    check(gl.rgba(2, 1) == 0x00ffffff && gl.rgba(0, 0) == 0xff0000ff, "clip, color mask and scissor");
    gl.call("glDisable", 0xc11);
    gl.call("glViewport", 1, 0, 1, 2);
    gl.call("glColorMask", 1, 1, 1, 1);
    gl.call("glDrawArrays", 4, 0, 3);
    check(gl.rgba(1, 0) == 0x00ff00ff && gl.rgba(0, 0) == 0xff0000ff, "viewport origin and extent");
    // The clockwise triangle covers the viewport. Masked clear changes one pixel of the back-face test.
    gl.call("glViewport", 0, 0, 4, 4);
    gl.call("glClearStencil", 0xa0);
    gl.call("glClear", 0x4400);
    gl.call("glEnable", 0xc11);
    gl.call("glScissor", 1, 0, 1, 1);
    gl.call("glStencilMask", 15);
    gl.call("glClearStencil", 5);
    gl.call("glClear", 0x400);
    gl.call("glDisable", 0xc11);
    gl.call("glEnable", 0xb90);
    gl.call("glStencilFunc", 0x200, 0, 255);
    gl.call("glStencilFuncSeparate", 0x405, 0x202, 0xa5, 255);
    gl.call("glStencilOp", 0x1e01, 0x1e00, 0x1e02); // REPLACE, KEEP, INCR
    gl.call("glDrawArrays", 4, 0, 3);
    check(gl.rgba(1, 0) == 0x00ff00ff && gl.rgba(0, 0) == 0x0000ffff, "back-face stencil and masked scissor");
    gl.call("glClear", 0x4000);
    gl.call("glStencilFunc", 0x202, 6, 15);
    gl.call("glEnable", 0xb71);
    gl.call("glDepthFunc", 0x200);
    gl.call("glStencilOpSeparate", 0x405, 0x1e00, 0x150a, 0x1e00);
    gl.call("glDrawArrays", 4, 0, 3);
    gl.call("glDepthFunc", 0x201);
    gl.call("glDisable", 0xb71);
    gl.call("glStencilFunc", 0x202, 0xa9, 255);
    gl.call("glDrawArrays", 4, 0, 3);
    check(gl.rgba(1, 0) == 0x00ff00ff && gl.rgba(0, 0) == 0x0000ffff, "stencil increment then masked invert on depth failure");
    gl.call("glDisable", 0xb90);
    gl.call("glStencilMask", -1);
    gl.call("glDeleteProgram", program);
    check((int) gl.call("glIsProgram", program) == 1, "current program remains live");
    gl.call("glUseProgram", 0);
    check((int) gl.call("glIsProgram", program) == 0 && (int) gl.call("glGetError") == 0, "program release");

    // VBO + EBO + mat4 uniform + depth test + blending + culling + 2D texture sampling.
    gl.call("glViewport", 0, 0, 4, 4);
    gl.call("glClearColor", 0, 0, 0, one);
    gl.call("glClearDepthf", one);
    gl.call("glClear", 0x4100);
    int vboVs = gl.compile(0x8b31, """
        attribute vec3 aPos;
        attribute vec2 aUv;
        uniform mat4 uMvp;
        varying vec2 vUv;
        void main() {
          vUv = aUv;
          gl_Position = uMvp * vec4(aPos, 1.0);
        }
        """, true);
    int vboFs = gl.compile(0x8b30, """
        precision mediump float;
        uniform sampler2D uTex;
        uniform vec4 uTint;
        varying vec2 vUv;
        void main() {
          gl_FragColor = texture2D(uTex, vUv) * uTint;
        }
        """, true);
    int texProg = (int) gl.call("glCreateProgram");
    gl.call("glAttachShader", texProg, vboVs);
    gl.call("glAttachShader", texProg, vboFs);
    gl.linked(texProg, true);
    gl.call("glUseProgram", texProg);
    int posLoc = (int) gl.call("glGetAttribLocation", texProg, "aPos");
    int uvLoc = (int) gl.call("glGetAttribLocation", texProg, "aUv");
    int mvpLoc = (int) gl.call("glGetUniformLocation", texProg, "uMvp");
    int texLoc = (int) gl.call("glGetUniformLocation", texProg, "uTex");
    int tintLoc = (int) gl.call("glGetUniformLocation", texProg, "uTint");
    check(posLoc >= 0 && uvLoc >= 0 && mvpLoc >= 0 && texLoc >= 0 && tintLoc >= 0, "textured program locations");

    int[] status = new int[1];
    gl.call("glGetProgramiv", texProg, 0x8b89, status, 0);
    check(status[0] == 2, "two active attributes");
    gl.call("glGetProgramiv", texProg, 0x8b8a, status, 0);
    check(status[0] == 5, "longest attribute includes its terminator");
    byte[] names = {1, 1, 1, 1, 1};
    gl.call("glGetActiveAttrib", texProg, 0, 3, attribute, 0, attribute, 1, attribute, 2, names, 1);
    check(attribute[0] == 2 && attribute[1] == 1 && attribute[2] == 0x8b51
        && java.util.Arrays.equals(names, new byte[]{1, 'a', 'P', 0, 1}), "truncated vec3 attribute name");
    check("aUv".equals(gl.call("glGetActiveAttrib", texProg, 1, attribute, 0, attribute, 1))
        && attribute[0] == 1 && attribute[1] == 0x8b50, "second active attribute");

    // 2x1 RGBA texture on unit 1: left pixel red (255,0,0,255), right pixel blue (0,0,255,255).
    int[] texIds = new int[1];
    gl.call("glGenTextures", 1, texIds, 0);
    gl.call("glActiveTexture", 0x84c1); // GL_TEXTURE1
    gl.call("glBindTexture", 0xde1, texIds[0]);
    gl.call("glTexParameteri", 0xde1, 0x2800, 0x2600); // GL_NEAREST
    gl.call("glTexParameteri", 0xde1, 0x2801, 0x2600);
    gl.call("glTexParameteri", 0xde1, 0x2802, 0x812f); // GL_CLAMP_TO_EDGE
    gl.call("glTexParameteri", 0xde1, 0x2803, 0x812f);
    var texData = java.nio.ByteBuffer.wrap(new byte[]{(byte) 255, 0, 0, (byte) 255, 0, 0, (byte) 255, (byte) 255});
    gl.call("glTexImage2D", 0xde1, 0, 0x1908, 2, 1, 0, 0x1908, 0x1401, texData);
    gl.call("glTexSubImage2D", 0xde1, 0, Integer.MAX_VALUE, 0, 2, 1, 0x1908, 0x1401, texData);
    check((int) gl.call("glGetError") == 0x501, "texture offset overflow");
    gl.call("glUniform1i", texLoc, 1);
    gl.call("glUniform4f", tintLoc, one, one, one, one);
    float[] identity = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
    gl.call("glUniformMatrix4fv", mvpLoc, 1, 0, identity, 0);

    // Interleaved VBO (x, y, z, u, v) + EBO (unsigned short indices) for a fullscreen CCW quad at z=0.0.
    int[] bufs = new int[2];
    gl.call("glGenBuffers", 2, bufs, 0);
    gl.call("glBindBuffer", 0x8892, bufs[0]);
    var verts = java.nio.FloatBuffer.wrap(new float[]{
        -1f, -1f, 0f, 0f, 0f,
         1f, -1f, 0f, 1f, 0f,
         1f,  1f, 0f, 1f, 1f,
        -1f,  1f, 0f, 0f, 1f
    });
    gl.call("glBufferData", 0x8892, 20 * 4, verts, 0x88e4);
    gl.call("glBindBuffer", 0x8893, bufs[1]);
    var idx = java.nio.ShortBuffer.wrap(new short[]{0, 1, 2, 0, 2, 3});
    gl.call("glBufferData", 0x8893, 6 * 2, idx, 0x88e4);
    gl.call("glEnableVertexAttribArray", posLoc);
    gl.call("glVertexAttribPointer", posLoc, 3, 0x1406, 0, 20, 0);
    gl.call("glEnableVertexAttribArray", uvLoc);
    gl.call("glVertexAttribPointer", uvLoc, 2, 0x1406, 0, 20, 16);
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check((int) gl.call("glGetError") == 0x502, "indexed draw exceeds the final UV, not the position");
    gl.call("glDrawArrays", 4, 0, 4);
    check((int) gl.call("glGetError") == 0x502, "array draw exceeds the final UV");
    gl.call("glVertexAttribPointer", uvLoc, 2, 0x1406, 0, 20, 12);

    gl.call("glEnable", 0xb71); // GL_DEPTH_TEST
    gl.call("glDepthFunc", 0x201); // GL_LESS
    gl.call("glEnable", 0xb44); // GL_CULL_FACE
    gl.call("glCullFace", 0x405); // GL_BACK
    gl.call("glFrontFace", 0x901); // GL_CCW
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check(gl.rgba(0, 0) == 0xff0000ff && gl.rgba(3, 0) == 0x0000ffff, "VBO/EBO textured quad");

    // A farther quad (translated to z = +0.5) must fail depth test against z = 0.0.
    float[] pushFar = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0.5f,1};
    gl.call("glUniformMatrix4fv", mvpLoc, 1, 0, pushFar, 0);
    gl.call("glUniform4f", tintLoc, 0, one, 0, one);
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check(gl.rgba(0, 0) == 0xff0000ff, "depth test rejects farther quad");

    // Flip front face to CW: our CCW quad is now back-facing and must be culled even when nearer (z = -0.5).
    float[] pullNear = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,-0.5f,1};
    gl.call("glUniformMatrix4fv", mvpLoc, 1, 0, pullNear, 0);
    gl.call("glFrontFace", 0x900); // GL_CW
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check(gl.rgba(0, 0) == 0xff0000ff, "backface culling skips back-facing quad");

    // Restore CCW, enable alpha blending (50% green tint over solid red/blue), draw nearer.
    gl.call("glFrontFace", 0x901);
    gl.call("glEnable", 0xbe2); // GL_BLEND
    gl.call("glBlendFunc", 0x302, 0x303); // SRC_ALPHA, ONE_MINUS_SRC_ALPHA
    int half = Float.floatToRawIntBits(0.5f);
    // Tint white texture or modulate: on pixel (0,0) texture is red (1,0,0,1) * tint(0,1,1,0.5) -> (0,0,0,0.5) over (1,0,0,1) -> (0.5,0,0,0.75)
    gl.call("glUniform4f", tintLoc, 0, one, one, half);
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    int blended = gl.rgba(0, 0);
    int br = (blended >>> 24) & 255;
    check(br >= 126 && br <= 129, "blended red channel=" + br);

    gl.call("glDisable", 0xbe2);
    gl.call("glDisable", 0xb44);
    gl.call("glDisable", 0xb71);

    // Read back a 2D upload, draw through an attachment, then sample the same texture on the pbuffer.
    int[] objects = new int[3];
    gl.call("glGenFramebuffers", 1, objects, 0);
    gl.call("glGenRenderbuffers", 1, objects, 1);
    gl.call("glGenTextures", 1, objects, 2);
    gl.call("glBindTexture", 0xde1, objects[2]);
    gl.call("glTexStorage2D", 0xde1, 1, 0x8058, 1, 2);
    gl.call("glTexParameteri", 0xde1, 0x2800, 0x2600);
    gl.call("glTexSubImage2D", 0xde1, 0, 0, 0, 1, 2, 0x1908, 0x1401, texData);
    gl.call("glBindFramebuffer", 0x8d40, objects[0]);
    gl.call("glFramebufferTexture2D", 0x8d40, 0x8ce0, 0xde1, objects[2], 0);
    check(gl.rgba(0, 0) == 0xff0000ff && gl.rgba(0, 1) == 0x0000ffff, "texture attachment row order");
    gl.call("glBindRenderbuffer", 0x8d41, objects[1]);
    gl.call("glRenderbufferStorage", 0x8d41, 0x8d48, 1, 2);
    gl.call("glFramebufferRenderbuffer", 0x8d40, 0x8d20, 0x8d41, objects[1]);
    gl.call("glGetFramebufferAttachmentParameteriv", 0x8d40, 0x8d20, 0x8cd1, status, 0);
    check(status[0] == objects[1], "stencil attachment name");
    gl.call("glEnable", 0xc11);
    gl.call("glScissor", 0, 1, 1, 1);
    gl.call("glClearColor", 0, one, 0, one);
    gl.call("glClear", 0x4000);
    gl.call("glDisable", 0xc11);
    gl.call("glBindFramebuffer", 0x8d40, 0);
    gl.call("glUniformMatrix4fv", mvpLoc, 1, 0, identity, 0);
    gl.call("glUniform4f", tintLoc, one, one, one, one);
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check(gl.rgba(0, 0) == 0xff0000ff && gl.rgba(0, 3) == 0x00ff00ff, "sample framebuffer pixels");
    // A sampler array contributes two nonzero samples and a 2D sampler contributes a third.
    gl.compile(0x8b30, "#if 1\nprecision mediump float; void main(){gl_FragColor=vec4(1.);}", false);
    int mixed = gl.compile(0x8b30, """
        #extension GL_OES_EGL_image_external : require
        #if defined(GL_OES_EGL_image_external)
        #define VIDEO samplerExternalOES
        #else
        #error missing external texture support
        #endif
        precision mediump float;
        uniform VIDEO frames[2];
        uniform sampler2D still;
        varying vec2 vUv;
        void main() {
          gl_FragColor = texture2D(frames[0], vUv) * .25 + .5 * texture2D(frames[1], vUv) + texture2D(still, vUv) * .25;
        }
        """, true);
    gl.call("glDetachShader", texProg, vboFs);
    gl.call("glAttachShader", texProg, mixed);
    gl.linked(texProg, true);
    int frames = (int) gl.call("glGetUniformLocation", texProg, "frames");
    check(frames >= 0 && (int) gl.call("glGetUniformLocation", texProg, "frames[1]") == frames + 1, "array locations");
    int[] info = new int[2];
    check("frames[0]".equals(gl.call("glGetActiveUniform", texProg, 1, info, 0, info, 1))
        && info[0] == 2 && info[1] == 0x8d66, "active sampler array");
    gl.call("glUniformMatrix4fv", (int) gl.call("glGetUniformLocation", texProg, "uMvp"), 1, 0, identity, 0);
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check((int) gl.call("glGetError") == 0x502, "different sampler types cannot share a texture unit");
    gl.call("glUniform1i", (int) gl.call("glGetUniformLocation", texProg, "still"), 1);
    gl.call("glUniform1iv", frames, 2, new int[]{2, 3}, 0);
    int[] videos = new int[2];
    gl.call("glGenTextures", 2, videos, 0);
    for (int i = 0; i < videos.length; i++) {
      gl.call("glActiveTexture", 0x84c2 + i);
      int color = i == 0 ? 0xff00ff00 : 0xff0000ff;
      check(egl.currentContext().triangles.external(videos[i], new Textures.Frame(1, 1, new int[]{color}, 0)), "external frame");
    }
    gl.call("glDrawElements", 4, 6, 0x1403, 0);
    check(gl.rgba(0, 0) == 0x404080ff && gl.rgba(0, 3) == 0x008080ff, "weighted external and 2D samples");
    gl.call("glDeleteTextures", 2, videos, 0);
    gl.call("glDeleteShader", mixed);
    gl.call("glDeleteFramebuffers", 1, objects, 0);
    gl.call("glDeleteRenderbuffers", 1, objects, 1);
    gl.call("glDeleteTextures", 1, objects, 2);
    gl.call("glBindBuffer", 0x8892, 0);
    gl.call("glBindBuffer", 0x8893, 0);
    gl.call("glDeleteBuffers", 2, bufs, 0);
    gl.call("glDeleteTextures", 1, texIds, 0);
    gl.call("glUseProgram", 0);
    gl.call("glDeleteProgram", texProg);
    gl.call("glDeleteShader", vboVs);
    gl.call("glDeleteShader", vboFs);
    check((int) gl.call("glGetError") == 0, "no GL errors after full ES2 pipeline");
  }

  private static void egl() throws Exception {
    Vm vm = new Vm(java.util.List.of(), "dev.apksim.graphics");
    String base = "Landroid/opengl/EGL", display = base + "Display;", surface = base + "Surface;", context = base + "Context;";
    class Calls {
      Object call(String name, String type, Object... args) {
        return Platform.invoke(vm, name.startsWith("egl") ? base + "14;" : "Landroid/opengl/GLES20;", name + "()" + type, null, args);
      }
    }
    var info = (Vm.Obj) Platform.invoke(vm, Processes.MANAGER, "getDeviceConfigurationInfo()Landroid/content/pm/ConfigurationInfo;",
        vm.framework.context.instance(Processes.MANAGER), new Object[0]);
    int version = (int) Beans.value(info, "reqGlEsVersion", "I");
    check(version == 0x30000 && "3.0".equals(vm.call(info, "getGlEsVersion", "()Ljava/lang/String;")), "device GLES version");
    Calls gl = new Calls();
    int[] out = {-1, -1, -1};
    vm.framework.graphics.gles = false; // --gles off
    check(gl.call("eglGetDisplay", display, 0) == vm.framework.context.instance(display) && (int) gl.call("eglGetError", "I") == 0x3000,
        "a device without OpenGL has no display, which is not an error");
    check((int) gl.call("eglInitialize", "Z", vm.framework.context.instance(display), out, 1, out, 2) == 0, "nothing to initialize");
    vm.framework.graphics.gles = true;
    Object d = gl.call("eglGetDisplay", display, 0);
    check(d != vm.framework.context.instance(display), "default EGL display");
    check((int) gl.call("eglInitialize", "Z", d, out, 1, out, 2) == 1 && out[1] == 1 && out[2] == 4, "EGL version");
    Object[] configs = new Object[2];
    int[] attrs = {0x3040, 0x40, 0x3033, 1, 0x3024, 8, 0x3026, 8, 0x3038}; // ES3, eight stencil bits
    check((int) gl.call("eglChooseConfig", "Z", d, attrs, 0, configs, 1, 1, out, 0) == 1 && out[0] == 1, "ES3 config");
    Object rgba = configs[1];
    check((int) gl.call("eglGetConfigs", "Z", d, null, 0, 0, out, 0) == 1 && out[0] == 2, "count both configs");
    Object[] both = new Object[3];
    check((int) gl.call("eglGetConfigs", "Z", d, both, 1, 2, out, 0) == 1 && out[0] == 2
        && both[0] == null && both[1] == rgba && both[2] != rgba, "RGBA first, then RGBX");
    Object rgbx = both[2];
    for (int[] want : new int[][]{{0x3021, 1, 0x3038}, {0x3020, 32, 0x3038}}) {
      check((int) gl.call("eglChooseConfig", "Z", d, want, 0, both, 0, 2, out, 0) == 1
          && out[0] == 1 && both[0] == rgba, "alpha and 32-bit requests exclude RGBX");
    }
    check((int) gl.call("eglGetConfigAttrib", "Z", d, rgbx, 0x3028, out, 0) == 1, "RGBX ID");
    int rgbxId = out[0];
    check((int) gl.call("eglChooseConfig", "Z", d, new int[]{0, 0x3028, rgbxId, 0x3038}, 1, both, 0, 2, out, 0) == 1
        && out[0] == 1 && both[0] == rgbx, "choose RGBX by ID");
    Object empty = vm.framework.context.instance(context);
    Object opaque = gl.call("eglCreateContext", context, d, rgbx, empty, new int[]{0x3098, 2, 0x3038}, 0);
    Object opaqueBuffer = gl.call("eglCreatePbufferSurface", surface, d, rgbx, new int[]{0x3057, 1, 0x3056, 1, 0x3038}, 0);
    check((int) gl.call("eglQueryContext", "Z", d, opaque, 0x3028, out, 0) == 1 && out[0] == rgbxId, "context config");
    check((int) gl.call("eglQuerySurface", "Z", d, opaqueBuffer, 0x3028, out, 0) == 1 && out[0] == rgbxId, "pbuffer config");
    gl.call("eglDestroyContext", "Z", d, opaque);
    gl.call("eglDestroySurface", "Z", d, opaqueBuffer);
    Object c = gl.call("eglCreateContext", context, d, configs[1], empty, new int[]{0x3098, 2, 0x3038}, 0);
    check((int) gl.call("eglQueryContext", "Z", d, c, 0x3098, out, 0) == 1 && out[0] == 2, "ES 2 context version");
    Object c3 = gl.call("eglCreateContext", context, d, configs[1], empty, new int[]{0x3098, 3, 0x3038}, 0);
    check((int) gl.call("eglQueryContext", "Z", d, c3, 0x3098, out, 0) == 1 && out[0] == 3, "ES 3 context version");
    Object p = gl.call("eglCreatePbufferSurface", surface, d, configs[1], new int[]{0x3057, 4, 0x3056, 4, 0x3038}, 0);
    check((int) gl.call("eglMakeCurrent", "Z", d, p, p, c3) == 1, "bind ES3");
    check(gl.call("glGetString", "Ljava/lang/String;", 0x1f02).toString().startsWith("OpenGL ES 3.0"), "GL ES3 version string");
    gl.call("glGetIntegerv", "V", 0x821b, out, 0);
    check(out[0] == 3, "GL_MAJOR_VERSION=3");
    // Exercise ES 3.0 shader (#version 300 es) + VAO.
    int[] vaos = new int[1];
    Platform.invoke(vm, "Landroid/opengl/GLES30;", "glGenVertexArrays(I[II)V", null, new Object[]{1, vaos, 0});
    Platform.invoke(vm, "Landroid/opengl/GLES30;", "glBindVertexArray(I)V", null, new Object[]{vaos[0]});
    int v3 = (int) gl.call("glCreateShader", "I", 0x8b31);
    gl.call("glShaderSource", "V", v3, "#version 300 es\nlayout(location = 0) in vec2 aPos;\nvoid main(){ gl_Position = vec4(aPos, 0.0, 1.0); }");
    gl.call("glCompileShader", "V", v3);
    int f3 = (int) gl.call("glCreateShader", "I", 0x8b30);
    gl.call("glShaderSource", "V", f3, "#version 300 es\nprecision mediump float;\nout vec4 fragColor;\nvoid main(){ fragColor = vec4(0.0, 1.0, 0.0, 1.0); }");
    gl.call("glCompileShader", "V", f3);
    int p3 = (int) gl.call("glCreateProgram", "I");
    gl.call("glAttachShader", "V", p3, v3);
    gl.call("glAttachShader", "V", p3, f3);
    gl.call("glLinkProgram", "V", p3);
    gl.call("glUseProgram", "V", p3);
    var tri3 = java.nio.FloatBuffer.wrap(new float[]{-1f, -1f, 3f, -1f, -1f, 3f});
    int[] vbo3 = new int[1]; // a vertex array object takes no vertices from client memory
    gl.call("glGenBuffers", "V", 1, vbo3, 0);
    gl.call("glBindBuffer", "V", 0x8892, vbo3[0]);
    gl.call("glBufferData", "V", 0x8892, 24, tri3, 0x88e4);
    gl.call("glVertexAttribPointer", "V", 0, 2, 0x1406, 0, 0, 0);
    gl.call("glEnableVertexAttribArray", "V", 0);
    gl.call("glDrawArrays", "V", 4, 0, 3);
    var px3 = java.nio.ByteBuffer.allocateDirect(4);
    gl.call("glReadPixels", "V", 1, 1, 1, 1, 0x1908, 0x1401, px3);
    check(px3.getInt(0) == 0x00ff00ff, "ES3 #version 300 es VAO draw");
    // A diagonal crosses exactly two of four samples at (0,0). A pixel-center-only
    // implementation would give either all green or all black after the resolve.
    int[] fb = new int[3];
    gl.call("glGenFramebuffers", "V", 1, fb, 0);
    gl.call("glGenRenderbuffers", "V", 1, fb, 1);
    gl.call("glBindFramebuffer", "V", 0x8d40, fb[0]);
    check((int) gl.call("glCheckFramebufferStatus", "I", 0x8d40) == 0x8cd7, "missing color attachment");
    gl.call("glBindRenderbuffer", "V", 0x8d41, fb[1]);
    gl.call("glRenderbufferStorageMultisample", "V", 0x8d41, 4, 0x8058, 4, 4);
    gl.call("glFramebufferRenderbuffer", "V", 0x8d40, 0x8ce0, 0x8d41, fb[1]);
    gl.call("glClearColor", "V", 0, 0, 0, Float.floatToIntBits(1));
    gl.call("glClear", "V", 0x4000);
    gl.call("glBufferSubData", "V", 0x8892, 0, 24, java.nio.FloatBuffer.wrap(new float[]{-1f, -1f, -.5f, -1f, -1f, -.5f}));
    gl.call("glDrawArrays", "V", 4, 0, 3);
    gl.call("glBindFramebuffer", "V", 0x8ca9, 0);
    gl.call("glBlitFramebuffer", "V", 0, 0, 4, 4, 0, 0, 4, 4, 0x4000, 0x2600);
    gl.call("glDeleteFramebuffers", "V", 1, fb, 0);
    gl.call("glDeleteRenderbuffers", "V", 1, fb, 1);
    gl.call("glReadPixels", "V", 0, 0, 1, 1, 0x1908, 0x1401, px3);
    check(px3.getInt(0) == 0x008000ff && (int) gl.call("glGetError", "I") == 0, "four-sample diagonal");
    // An attachment follows its layer through replacement, even when the layer disappears temporarily.
    int[] arrayTexture = new int[1];
    gl.call("glGenTextures", "V", 1, arrayTexture, 0);
    gl.call("glBindTexture", "V", 0x8c1a, arrayTexture[0]);
    var layers = java.nio.ByteBuffer.allocateDirect(8).putInt(0, 0x00ff00ff).putInt(4, 0xff0000ff);
    gl.call("glTexImage3D", "V", 0x8c1a, 0, 0x8058, 1, 1, 2, 0, 0x1908, 0x1401, layers);
    gl.call("glGenFramebuffers", "V", 3, fb, 0);
    gl.call("glBindFramebuffer", "V", 0x8d40, fb[2]);
    gl.call("glFramebufferTextureLayer", "V", 0x8d40, 0x8ce0, arrayTexture[0], 0, 0);
    gl.call("glBindFramebuffer", "V", 0x8ca8, fb[0]);
    gl.call("glBindFramebuffer", "V", 0x8ca9, fb[1]);
    for (int target : new int[]{0x8ca8, 0x8ca9})
      gl.call("glFramebufferTextureLayer", "V", target, 0x8ce0, arrayTexture[0], 0, 1);
    gl.call("glReadPixels", "V", 0, 0, 1, 1, 0x1908, 0x1401, px3);
    check(px3.getInt(0) == 0xff0000ff, "attached array layer");
    layers.putInt(0, 0xff00ffff).putInt(4, 0x0000ffff);
    gl.call("glTexImage3D", "V", 0x8c1a, 0, 0x8058, 1, 1, 2, 0, 0x1908, 0x1401, layers);
    gl.call("glReadPixels", "V", 0, 0, 1, 1, 0x1908, 0x1401, px3);
    check(px3.getInt(0) == 0x0000ffff, "redefined array layer");
    gl.call("glTexImage3D", "V", 0x8c1a, 0, 0x8058, 1, 1, 1, 0, 0x1908, 0x1401, null);
    check((int) gl.call("glCheckFramebufferStatus", "I", 0x8ca8) == 0x8cd6, "layer out of range");
    gl.call("glTexImage3D", "V", 0x8c1a, 0, 0x8058, 1, 1, 2, 0, 0x1908, 0x1401, layers);
    gl.call("glClear", "V", 0x4000);
    gl.call("glReadPixels", "V", 0, 0, 1, 1, 0x1908, 0x1401, px3);
    check(px3.getInt(0) == 0x000000ff, "clear through restored layer");
    int[] oversized = new int[SoftwareTriangles.MAX_IDS + 1]; // a limit of the software contexts
    oversized[0] = arrayTexture[0];
    if (Gles.get() == null) {
      gl.call("glDeleteTextures", "V", oversized.length, oversized, 0);
      check((int) gl.call("glGetError", "I") == 0x501, "invalid delete count");
    }
    check((int) gl.call("glCheckFramebufferStatus", "I", 0x8ca8) == 0x8cd5, "failed delete detached layer");
    gl.call("glDeleteTextures", "V", 1, arrayTexture, 0);
    for (int target : new int[]{0x8ca8, 0x8ca9})
      check((int) gl.call("glCheckFramebufferStatus", "I", target) == 0x8cd7, "deleted array detached");
    // The unbound framebuffer retains the original object through reuse and deletion of its name.
    gl.call("glBindTexture", "V", 0x8c1a, arrayTexture[0]);
    gl.call("glTexImage3D", "V", 0x8c1a, 0, 0x8058, 1, 1, 1, 0, 0x1908, 0x1401, layers.putInt(0, 0xffffffff));
    gl.call("glBindFramebuffer", "V", 0x8ca8, fb[2]);
    gl.call("glBindFramebuffer", "V", 0x8ca9, 0);
    gl.call("glDeleteTextures", "V", 1, arrayTexture, 0);
    gl.call("glBlitFramebuffer", "V", 0, 0, 1, 1, 0, 0, 1, 1, 0x4000, 0x2600);
    gl.call("glDeleteFramebuffers", "V", 3, fb, 0);
    gl.call("glReadPixels", "V", 0, 0, 1, 1, 0x1908, 0x1401, px3);
    // ANGLE detaches by name: deleting the texture that reused the name also detaches the original one here.
    boolean retained = px3.getInt(0) == 0xff00ffff && (int) gl.call("glGetError", "I") == 0;
    check(retained || Gles.get() != null, "retained layer blit");
    Platform.invoke(vm, "Landroid/opengl/GLES30;", "glBindVertexArray(I)V", null, new Object[]{0});
    Platform.invoke(vm, "Landroid/opengl/GLES30;", "glDeleteVertexArrays(I[II)V", null, new Object[]{1, vaos, 0});
    check((int) gl.call("eglMakeCurrent", "Z", d, p, p, c) == 1 && gl.call("eglGetCurrentContext", context) == c, "bind");
    String legacy = NoGpu.KHRONOS + "egl/EGL";
    Object api = vm.callStatic(legacy + "Context;", "getEGL", "()" + legacy + ";");
    Object bound = vm.call(api, "eglGetCurrentDisplay", "()" + legacy + "Display;");
    Object noSurface = vm.framework.context.instance(legacy + "Surface;");
    Object noContext = vm.framework.context.instance(legacy + "Context;");
    String makeCurrent = "(" + legacy + "Display;" + legacy + "Surface;" + legacy + "Surface;" + legacy + "Context;)Z";
    check((int) vm.call(api, "eglMakeCurrent", makeCurrent, bound, noSurface, noSurface, noContext) == 1
        && gl.call("eglGetCurrentContext", context) == empty, "EGL10 unbinds EGL14 current context");
    check((int) gl.call("eglMakeCurrent", "Z", d, p, p, c) == 1, "rebind after legacy unbind");
    check((int) gl.call("eglDestroyContext", "Z", d, c3) == 1, "destroy ES3 context");
    var worker = new java.util.concurrent.FutureTask<>(() -> gl.call("eglGetCurrentContext", context) == empty
        && (int) gl.call("eglMakeCurrent", "Z", d, p, p, c) == 0 && (int) gl.call("eglGetError", "I") == 0x3002);
    new Thread(worker, "apksim-egl-test").start();
    check(worker.get() && (int) gl.call("eglGetError", "I") == 0x3000, "thread-local context and EGL errors");
    int one = Float.floatToIntBits(1);
    gl.call("glClearColor", "V", one, 0, 0, one);
    gl.call("glClear", "V", 0x4000);
    gl.call("glEnable", "V", 0xc11);
    gl.call("glScissor", "V", 0, 0, 1, 1);
    gl.call("glClearColor", "V", 0, one, 0, one);
    gl.call("glClear", "V", 0x4000);
    var pixels = java.nio.ByteBuffer.allocateDirect(24);
    gl.call("glReadPixels", "V", 0, 0, 3, 2, 0x1908, 0x1401, pixels);
    check(pixels.position() == 0 && pixels.getInt(0) == 0x00ff00ff && pixels.getInt(12) == 0xff0000ff, "bottom-left pixels");
    gl.call("glDisable", "V", 0xc11);
    gl.call("glColorMask", "V", 0, 0, 1, 0);
    gl.call("glClearColor", "V", one, 0, one, 0);
    gl.call("glClear", "V", 0x4000);
    gl.call("glReadPixels", "V", 0, 0, 3, 2, 0x1908, 0x1401, pixels);
    check(pixels.getInt(0) == 0x00ffffff && pixels.getInt(12) == 0xff00ffff, "a clear keeps masked channels");
    gl.call("glEnable", "V", 0xb71);
    check((int) gl.call("glIsEnabled", "Z", 0xb71) == 1 && (int) gl.call("glGetError", "I") == 0, "depth test");
    gl.call("glEnable", "V", 1);
    check((int) gl.call("glGetError", "I") == 0x500, "unknown capability");
    check(gl.call("glGetString", "Ljava/lang/String;", 0x1f02).toString().startsWith("OpenGL ES 2.0") || Gles.get() != null, "GL version");
    gl.call("glGetIntegerv", "V", 0xd33, out, 0);
    check(out[0] >= 4096, "largest texture");
    gl.call("glGetIntegerv", "V", 0xd57, out, 0);
    check(out[0] == 8, "default stencil buffer");
    if (Gles.get() == null) triangles(vm.framework.graphics.egl); // the shader subset that software draws
    Object ten = Platform.invoke(vm, "Ljavax/microedition/khronos/egl/EGLContext;", "getGL()Ljavax/microedition/khronos/opengles/GL;", (Vm.Obj) c, new Object[0]);
    check(vm.isInstance(ten, "Ljavax/microedition/khronos/opengles/GL11;") && vm.isInstance(ten, "Ljavax/microedition/khronos/opengles/GL10Ext;"), "GL object");
    Object texture = vm.construct(Textures.TYPE, "(I)V", 0);
    vm.call(texture, "setDefaultBufferSize", "(II)V", 17, 9);
    Vm.Obj producer = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", texture);
    GuestSurface buffer = (GuestSurface) producer.data;
    for (int width : new int[]{23, 17}) {
      Object stale = width == 23 ? vm.call(producer, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", (Object) null)
          : vm.call(producer, "lockHardwareCanvas", "()Landroid/graphics/Canvas;");
      vm.call(texture, "setDefaultBufferSize", "(II)V", width, 9);
      vm.call(producer, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", stale);
      check(buffer.valid() && !buffer.painted(), "a resize retires the canvas already locked");
      Object fresh = vm.call(producer, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", (Object) null);
      check((int) vm.call(fresh, "getWidth", "()I") == width, "the next canvas uses the new size");
      vm.call(producer, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", fresh);
      check(buffer.painted(), "the resized producer accepts new frames");
    }
    vm.call(buffer.wrapper(), "release", "()V");
    check(buffer.valid() && buffer.painted(), "a wrapper does not own the texture producer");
    Vm.Obj wrapper = buffer.wrapper();
    try (Parcels parcel = new Parcels()) {
      Parcels.write(vm, GuestSurface.SURFACE, producer, parcel, 0);
      parcel.setPosition(0);
      vm.call(wrapper, "readFromParcel", "(" + Parcels.TYPE + ")V", Parcels.peer(vm, parcel));
    }
    GuestSurface copy = (GuestSurface) wrapper.data;
    check(copy != buffer && copy.valid(), "a parcel gives a wrapper its own producer");
    vm.call(wrapper, "release", "()V");
    check((int) vm.call(wrapper, "isValid", "()Z") == 0 && producer.data == buffer && buffer.valid(), "the wrapper releases only its new producer");
    vm.call(producer, "release", "()V");
    vm.call(texture, "setDefaultBufferSize", "(II)V", 17, 9);
    check((int) vm.call(producer, "isValid", "()Z") == 0, "texture resize cannot revive a released Surface");
    // The APK can count retained producers only on the default engine. Here each one that
    // release or readFromParcel let go of is to go with the collector.
    var left = new java.util.ArrayList<>(java.util.List.of(new java.lang.ref.WeakReference<>(buffer), new java.lang.ref.WeakReference<>(copy)));
    buffer = copy = null;
    Vm.Obj other = vm.construct(Textures.TYPE, "(Z)V", 0);
    Vm.Obj receiver = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", other);
    Vm.Obj sender = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", texture);
    try (Parcels parcel = new Parcels()) {
      Vm.Obj peer = Parcels.peer(vm, parcel);
      vm.call(sender, "writeToParcel", "(" + Parcels.TYPE + "I)V", peer, 1); // PARCELABLE_WRITE_RETURN_VALUE
      check((int) vm.call(sender, "isValid", "()Z") == 0, "returning a Surface releases the sender");
      for (int i = 0; i < 2; i++) {
        left.add(new java.lang.ref.WeakReference<>((GuestSurface) receiver.data));
        parcel.setPosition(0);
        vm.call(receiver, "readFromParcel", "(" + Parcels.TYPE + ")V", peer);
        check(((GuestSurface) receiver.data).texture() == texture, "readFromParcel replaces the previous producer");
      }
    }
    for (int i = 0; i < 100 && left.stream().anyMatch(r -> r.get() != null); i++) { System.gc(); Thread.sleep(20); }
    check(left.stream().allMatch(r -> r.get() == null), "a producer stays after its Surface let go");
    GuestSurface received = (GuestSurface) receiver.data;
    check(received.valid() && received.texture() == texture, "the received producer survives parcel recycling");
    vm.call(receiver, "release", "()V");
    vm.call(other, "release", "()V");
    Object target = gl.call("eglCreateWindowSurface", surface, d, configs[1], texture, null, 0);
    check((int) gl.call("eglQuerySurface", "Z", d, target, 0x3057, out, 0) == 1 && out[0] == 17,
        "standalone SurfaceTexture width");
    check((int) gl.call("eglMakeCurrent", "Z", d, target, target, c) == 1, "bind standalone texture");
    check((int) gl.call("eglSwapBuffers", "Z", d, target) == 1, "post standalone texture");
    vm.call(texture, "release", "()V");
    check((int) gl.call("eglSwapBuffers", "Z", d, target) == 0 && (int) gl.call("eglGetError", "I") == 0x300b,
        "released texture rejects new frames");
    check((int) gl.call("eglDestroySurface", "Z", d, target) == 1, "destroy texture surface");
    // A draw before traversal makes the texture. A guest Canvas reading a frame can
    // swap again, or lose the entire display, without invalidating its own snapshot.
    vm.framework.launch("Landroid/app/Activity;");
    Object activity = vm.framework.stack.element().activity;
    Vm.Obj peer = vm.construct("Landroid/view/TextureView;", "(Landroid/content/Context;)V", activity);
    vm.call(activity, "setContentView", "(Landroid/view/View;)V", peer);
    vm.call(peer, "layout", "(IIII)V", 0, 0, 4, 4);
    vm.call(peer, "draw", "(Landroid/graphics/Canvas;)V", vm.construct("Landroid/graphics/Canvas;"));
    Surfaces.Texture view = (Surfaces.Texture) peer.data;
    check(view.isAvailable(), "texture on first draw");
    Object window = gl.call("eglCreateWindowSurface", surface, d, configs[1], view.getSurfaceTexture(), null, 0);
    check((int) gl.call("eglMakeCurrent", "Z", d, window, window, c) == 1, "bind view");
    gl.call("glColorMask", "V", 1, 1, 1, 1);
    gl.call("glClearColor", "V", one, 0, 0, one);
    gl.call("glClear", "V", 0x4000);
    gl.call("eglSwapBuffers", "Z", d, window);
    var first = view.acquire();
    gl.call("glClearColor", "V", 0, one, 0, one);
    gl.call("glClear", "V", 0x4000);
    gl.call("eglSwapBuffers", "Z", d, window);
    var second = view.acquire();
    view.release(second);
    gl.call("eglSwapBuffers", "Z", d, window);
    var last = view.acquire();
    view.release(last);
    Object none = vm.framework.context.instance(surface);
    check((int) gl.call("eglMakeCurrent", "Z", d, none, none, empty) == 1, "unbind");
    check((int) gl.call("eglDestroySurface", "Z", d, p) == 1 && (int) gl.call("eglDestroyContext", "Z", d, c) == 1, "destroy");
    check((int) gl.call("eglMakeCurrent", "Z", d, p, p, c) == 0 && (int) gl.call("eglGetError", "I") == 0x3006, "deleted context");
    gl.call("eglInitialize", "Z", d, out, 0, out, 1); // a second user of the display
    check((int) gl.call("eglTerminate", "Z", d) == 1 && (int) gl.call("eglGetConfigs", "Z", d, null, 0, 0, out, 0) == 1, "still initialized");
    pixel(Bitmaps.image(second.bitmap), 0, 0, 0xff00ff00);
    check((int) gl.call("eglTerminate", "Z", d) == 1 && (int) gl.call("eglGetConfigs", "Z", d, null, 0, 0, out, 0) == 0, "terminate");
    check(second.bitmap.data instanceof Bitmaps.Gone, "retired picture freed with display");
    pixel(Bitmaps.image(first.bitmap), 0, 0, 0xffff0000);
    view.release(first);
    check(first.bitmap.data instanceof Bitmaps.Gone, "reader outlives display");
    pixel(Bitmaps.image(last.bitmap), 0, 0, 0xff00ff00);
    vm.call(activity, "setContentView", "(Landroid/view/View;)V", vm.construct("Landroid/view/View;", "(Landroid/content/Context;)V", activity));
    check(last.bitmap.data instanceof Bitmaps.Gone, "last frame freed with view");
  }

  /** What alpha an app writes shows only in a surface whose format has it, and swaps go at the display's rate. */
  private static void eglAlpha() {
    Vm vm = new Vm(java.util.List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Object activity = vm.framework.stack.element().activity;
    String base = "Landroid/opengl/EGL";
    for (int format : new int[]{-1, -3}) {
      Vm.Obj view = vm.construct(GuestSurface.VIEW, "(Landroid/content/Context;)V", activity);
      Vm.Obj holder = (Vm.Obj) vm.call(view, "getHolder", "()" + GuestSurface.HOLDER);
      vm.call(holder, "setFormat", "(I)V", format);
      vm.call(activity, "setContentView", "(Landroid/view/View;)V", view);
      vm.framework.tick();
      SoftwareEgl egl = vm.framework.graphics.egl;
      int[] out = new int[1];
      Object[] configs = new Object[1];
      Object d = egl.call(vm, "eglGetDisplay", base + "Display;", new Object[]{0});
      egl.call(vm, "eglInitialize", "Z", new Object[]{d, null, 0, null, 0});
      egl.call(vm, "eglChooseConfig", "Z", new Object[]{d, new int[]{0x3025, 16, 0x3038}, 0, configs, 0, 1, out, 0});
      check(out[0] == 1, "a configuration with depth");
      Object c = egl.call(vm, "eglCreateContext", base + "Context;", new Object[]{d, configs[0], vm.framework.context.instance(base + "Context;"), new int[]{0x3098, 2, 0x3038}, 0});
      Object s = egl.call(vm, "eglCreateWindowSurface", base + "Surface;", new Object[]{d, configs[0], holder, null, 0});
      check((int) egl.call(vm, "eglMakeCurrent", "Z", new Object[]{d, s, s, c}) == 1, "window surface");
      int half = Float.floatToIntBits(.5f), some = Float.floatToIntBits(.4f);
      egl.gl("glClearColor", new Object[]{some, 0, 0, half});
      long start = System.nanoTime();
      for (int i = 0; i < 12; i++) { egl.gl("glClear", new Object[]{0x4000}); egl.call(vm, "eglSwapBuffers", "Z", new Object[]{d, s}); }
      check(System.nanoTime() - start > 80_000_000, "swaps wait for the display");
      BufferedImage drawn = GuestCanvas.buffer(822, 1782);
      Vm.Obj canvas = new GuestCanvas(GuestCanvas.graphics(drawn), 822, 1782, null).peer;
      vm.call(view, "draw", "(Landroid/graphics/Canvas;)V", canvas);
      pixel(drawn, 400, 900, format == -1 ? 0xff660000 : 0x80cb0000); // premultiplied, as GL writes it
      // The surface goes with its window, as when the app leaves the screen.
      ((Widget) view.data).attachedWin().show(false);
      check((int) vm.call(vm.call(holder, "getSurface", "()" + GuestSurface.SURFACE), "isValid", "()Z") == 0, "surface of a hidden window");
      ((Widget) view.data).attachedWin().show(true);
      vm.framework.tick();
      check((int) vm.call(vm.call(holder, "getSurface", "()" + GuestSurface.SURFACE), "isValid", "()Z") == 1, "surface of a window shown again");
      egl.call(vm, "eglReleaseThread", "Z", new Object[0]);
    }
  }

  /** A DEX HandlerThread clears a TextureView and swaps it into the window. */
  /** A large triangle's rows are shared between threads and a small one's are not. Both give the same picture. */
  private static void largeTriangles() throws Exception {
    Vm vm = new Vm(java.util.List.of(), "dev.apksim.graphics");
    SoftwareEgl egl = vm.framework.graphics.egl;
    String base = "Landroid/opengl/EGL";
    int width = 512, height = 256; // twice the pixels from which rows are shared, so that a half still is
    int[] out = new int[1];
    Object[] configs = new Object[1];
    Object d = egl.call(vm, "eglGetDisplay", base + "Display;", new Object[]{0});
    egl.call(vm, "eglInitialize", "Z", new Object[]{d, null, 0, null, 0});
    egl.call(vm, "eglChooseConfig", "Z", new Object[]{d, new int[]{0x3025, 16, 0x3038}, 0, configs, 0, 1, out, 0});
    Object c = egl.call(vm, "eglCreateContext", base + "Context;", new Object[]{d, configs[0], vm.framework.context.instance(base + "Context;"), new int[]{0x3098, 2, 0x3038}, 0});
    Object s = egl.call(vm, "eglCreatePbufferSurface", base + "Surface;", new Object[]{d, configs[0], new int[]{0x3057, width, 0x3056, height, 0x3038}, 0});
    check((int) egl.call(vm, "eglMakeCurrent", "Z", new Object[]{d, s, s, c}) == 1, "large surface");
    class Gl {
      Object call(String name, Object... args) {
        Object result = egl.gl(name, args);
        check(result != Platform.MISSING && (int) egl.gl("glGetError", new Object[0]) == 0, name);
        return result;
      }
    }
    Gl gl = new Gl();
    int program = (int) gl.call("glCreateProgram");
    for (String source : new String[]{
        "attribute vec4 aPos; attribute vec2 aUv; varying vec2 vUv; void main(){ gl_Position = aPos; vUv = aUv; }",
        "precision mediump float; uniform sampler2D uTex; varying vec2 vUv; void main(){ gl_FragColor = texture2D(uTex, vUv); }"}) {
      int shader = (int) gl.call("glCreateShader", source.startsWith("attribute") ? 0x8b31 : 0x8b30);
      gl.call("glShaderSource", shader, source);
      gl.call("glCompileShader", shader);
      gl.call("glAttachShader", program, shader);
    }
    gl.call("glLinkProgram", program);
    gl.call("glUseProgram", program);
    var random = new java.util.Random(7);
    byte[] texels = new byte[16 * 16 * 4];
    random.nextBytes(texels);
    int[] texture = new int[1];
    gl.call("glGenTextures", 1, texture, 0);
    gl.call("glBindTexture", 0xde1, texture[0]);
    gl.call("glTexParameteri", 0xde1, 0x2801, 0x2601);
    gl.call("glTexImage2D", 0xde1, 0, 0x1908, 16, 16, 0, 0x1908, 0x1401, java.nio.ByteBuffer.wrap(texels));
    gl.call("glUniform1i", gl.call("glGetUniformLocation", program, "uTex"), 0);
    gl.call("glViewport", 0, 0, width, height);
    gl.call("glEnable", 0xbe2);
    gl.call("glBlendFunc", 0x302, 0x303);
    gl.call("glEnable", 0xb71);
    gl.call("glDepthFunc", 0x203);
    float[][] scenes = new float[4][];
    for (int i = 0; i < scenes.length; i++) {
      scenes[i] = new float[6 * 6];
      for (int v = 0; v < 6; v++) {
        int corner = v < 3 ? v : v - 2; // two triangles over nearly all of the surface, each on its own slant
        float[] vertex = {(corner & 1) == 0 ? -1.2f : 1.3f, corner < 2 ? -1.1f : 1.4f, random.nextFloat() - .5f, 1 + random.nextFloat() / 4,
            random.nextFloat() * 2, random.nextFloat() * 2};
        System.arraycopy(vertex, 0, scenes[i], v * 6, 6);
      }
    }
    java.nio.ByteBuffer[] pictures = new java.nio.ByteBuffer[2];
    for (int k = 0; k < 2; k++) {
      gl.call("glDisable", 0xc11);
      gl.call("glClear", 0x4100);
      if (k == 1) gl.call("glEnable", 0xc11);
      for (float[] scene : scenes) {
        for (String name : new String[]{"aPos", "aUv"}) {
          int at = (int) gl.call("glGetAttribLocation", program, name);
          gl.call("glEnableVertexAttribArray", at);
          gl.call("glVertexAttribPointer", at, name.equals("aPos") ? 4 : 2, 0x1406, 0, 24,
              java.nio.FloatBuffer.wrap(scene).position(name.equals("aPos") ? 0 : 4));
        }
        for (int y = 0; y < height; y += k == 0 ? height : 16) { // sixteen rows at a time are too few to share
          if (k == 1) gl.call("glScissor", 0, y, width, 16);
          gl.call("glDrawArrays", 4, 0, 6);
        }
      }
      pictures[k] = java.nio.ByteBuffer.allocateDirect(width * height * 4);
      gl.call("glReadPixels", 0, 0, width, height, 0x1908, 0x1401, pictures[k]);
    }
    var colors = new java.util.HashSet<Integer>();
    for (int i = 0; i < width * height; i++) colors.add(pictures[0].getInt(i * 4));
    check(colors.size() > 1000, "a textured picture, not " + colors.size() + " colors");
    check(pictures[0].equals(pictures[1]), "rows drawn together and in strips");
    egl.call(vm, "eglReleaseThread", "Z", new Object[0]);
  }

  private static void eglWindow() throws Exception {
    Framework app = launch("glframe");
    try (var workers = app.vm.threads) {
      app.render();
      String result = app.command("open glframefixture://go?do=draw");
      check(result.equals("ok"), result);
      long end = System.nanoTime() + 5_000_000_000L;
      do {
        Thread.sleep(10);
        millis += 10;
        app.tick();
        workers.checkFailure();
        // Frame 1 from glframe-fixture's colour(1).
        if (app.render().getRGB(210, 360) == 0xff3c609a) return;
      } while (System.nanoTime() < end);
      throw new AssertionError("texture did not receive the EGL frame");
    }
  }

  private static void shadows() throws Exception {
    Framework app = launch("shadow");
    int backdrop = 0xffede4dc, dot = 0xff6a3de0;
    BufferedImage image = app.render();
    pixel(image, 20, 120, dot);
    pixel(image, 42, 242, backdrop);
    pixel(image, 250, 424, backdrop);
    for (int i = 0; i < 12; i++) pixel(image, 180 + 391 * (i % 2), 320 + 224 * (i / 2), -1);
    millis = 1000;
    app.tick();
    image = app.render();
    pixel(image, 20, 120, backdrop);
    pixel(image, 403, 120, dot);
    millis = 2000;
    app.tick();
    pixel(app.render(), 801, 120, dot);
    millis = 3000;
    app.tick();
    pixel(app.render(), 403, 120, dot);
    check(app.command("open other://go").startsWith("error:"), "unmatched link");
    String url = "shadowfixture://show?layer=true&shadow=";
    int path = open(app, url + "path").getRGB(250, 424);
    check((path & 255) < (backdrop & 255), "no blurred mask below card");
    pixel(open(app, url + "roundrect"), 250, 424, path);
    check(open(app, url + "elevation").getRGB(250, 424) != backdrop, "no elevation");
    pixel(open(app, url + "none"), 250, 424, backdrop);
  }

  private static void pictures() throws Exception {
    Framework app = launch("picture");
    BufferedImage image = app.render();
    pixel(image, 184, 520, -1);
    pixel(image, 320, 520, 0xffcc1414);
    String url = "picturefixture://go?do=";
    image = open(app, url + "t%69ck&n=2");
    pixel(image, 320, 520, 0xffcca414);
    millis += 16;
    app.tick();
    image = app.render();
    pixel(image, 248, 520, -1);
    check(image.getRGB(320, 520) != 0xffcc1414, "second frame did not post");
    int color = image.getRGB(320, 520);
    pixel(open(app, url + "scroll"), 248, 494, -1);
    pixel(open(app, url + "top"), 320, 520, color);
    check(open(app, url + "hide-self").getRGB(320, 520) != color, "texture not hidden");
    pixel(open(app, url + "show-self"), 320, 520, color);
    check(open(app, url + "away").getRGB(320, 520) != color, "texture still attached");
    pixel(open(app, url + "again"), 320, 520, color);
    pixel(open(app, url + "bitmap"), 128, 140, color);
    check(open(app, url + "no-bitmap").getRGB(128, 140) != color, "stale bitmap");
    open(app, url + "small");
    check(open(app, url + "tick").getRGB(360, 520) != color, "resized texture");
    image = open(app, url + "second");
    int second = image.getRGB(620, 520);
    check(open(app, url + "ticks").getRGB(620, 520) != second, "second texture did not post");
    open(app, url + "no-second");
    open(app, url + "dialog");
    check(app.nodes().contains("A window over the page"), "missing dialog");
    open(app, url + "no-dialog");
    check(!app.nodes().contains("A window over the page"), "stale dialog");
    app.command("keyboard soft on");
    open(app, url + "keyboard");
    check(app.imeInset() > 0, "hidden keyboard");
    open(app, url + "no-keyboard");
    check(app.imeInset() == 0, "visible keyboard");
    for (String step : new String[]{"tick-label", "tick-move", "tick-over", "header-over", "header-near",
        "header-back", "fade", "page-fade", "solid", "layer", "no-layer", "effect", "no-effect",
        "turn", "tilt", "straight", "grow", "transform", "no-transform", "not-small", "hide", "show"}) {
      open(app, url + step);
    }
    check(app.nodes().contains("01"), "missed label update");
  }

  private static void relativeBounds() {
    Vm vm = new Vm(java.util.List.of(), "toolbar");
    var context = vm.allocate("Landroid/content/Context;");
    var parent = vm.allocate("Landroid/widget/RelativeLayout;");
    vm.call(parent, "<init>", "(Landroid/content/Context;)V", context);
    View row = (View) parent.data;
    // The trailing anchor is declared after the constrained child in binary XML.
    for (int i = 1; i <= 3; i++) {
      var child = vm.allocate("Landroid/view/View;");
      vm.call(child, "<init>", "(Landroid/content/Context;)V", context);
      vm.call(child, "setId", "(I)V", i);
      var attrs = new Layouts.Attributes();
      attrs.items.add(new Layouts.Attr("", "layout_width", A.layout_width, new Resources.Value(16, i == 2 ? -1 : i * 24), null));
      attrs.items.add(new Layouts.Attr("", "layout_height", A.layout_height, new Resources.Value(16, -1), null));
      if (i == 2) {
        attrs.items.add(new Layouts.Attr("", "layout_toEndOf", A.layout_toEndOf, new Resources.Value(1, 1), null));
        attrs.items.add(new Layouts.Attr("", "layout_toStartOf", A.layout_toStartOf, new Resources.Value(1, 3), null));
      }
      if (i == 3) attrs.items.add(new Layouts.Attr("", "layout_alignParentEnd", A.layout_alignParentEnd, new Resources.Value(18, -1), null));
      var xml = vm.allocate("Landroid/util/AttributeSet;");
      xml.data = attrs;
      vm.call(parent, "addView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V",
          child, vm.call(parent, "generateLayoutParams", "(Landroid/util/AttributeSet;)Landroid/view/ViewGroup$LayoutParams;", xml));
    }
    vm.call(parent, "measure", "(II)V", 300 | 1 << 30, 64 | 1 << 30);
    vm.call(parent, "layout", "(IIII)V", 0, 0, 300, 64);
    Widget field = (Widget) row.children.get(1);
    check(field.l == 24 && field.width == 204 && ((Widget) row.children.get(2)).l == 228,
        "field overlaps toolbar " + field.l + "/" + field.width);
  }

  private static void surfaces() throws Exception {
    Vm vm = new Vm(java.util.List.of(), "surface");
    var peer = vm.allocate(GuestSurface.VIEW);
    Framework f = vm.framework;
    f.launch("Landroid/app/Activity;");
    var activity = f.stack.element().activity;
    vm.call(peer, "<init>", "(Landroid/content/Context;)V", activity);
    Object holder = vm.call(peer, "getHolder", "()Landroid/view/SurfaceHolder;");
    var surface = (Vm.Obj) vm.call(holder, "getSurface", "()Landroid/view/Surface;");
    GuestSurface buffer = (GuestSurface) surface.data;
    check(!buffer.valid(), "Surface valid before attach");
    // In the middle: the title bar covers the top of an edge-to-edge window.
    var size = vm.allocate("Landroid/widget/FrameLayout$LayoutParams;");
    vm.call(size, "<init>", "(III)V", 2, 2, 17);
    vm.call(activity, "setContentView", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V", peer, size);
    f.tick();
    check(buffer.valid() && buffer.width() == 2 && buffer.height() == 2, "Surface size");
    int[] argb = {0xffff0000, 0xff0000ff, 0, 0xff00ff00, 0xffffffff, 0};
    Thread worker = new Thread(() -> buffer.post(argb, 2, 2, 3));
    worker.start();
    worker.join();
    java.util.Arrays.fill(argb, 0);
    int[] at = new int[2];
    vm.call(peer, "getLocationOnScreen", "([I)V", at);
    BufferedImage image = f.render();
    pixel(image, at[0], at[1], 0xffff0000);
    pixel(image, at[0], at[1] + 1, 0xff00ff00);
    pixel(image, at[0] + 1, at[1] + 1, 0xffffffff);
    ((Widget) peer.data).lp.width = ((Widget) peer.data).lp.height = 4;
    vm.call(peer, "requestLayout", "()V");
    f.tick();
    check(buffer.width() == 4 && buffer.height() == 4, "Surface resize");
    buffer.post(new int[4], 2, 2, 2);
    buffer.detach();
    check(vm.call(surface, "isValid", "()Z").equals(0), "stale Surface after detach");
  }

  private static void gradients() {
    Vm vm = new Vm(java.util.List.of(), "gradient");
    Vm.Obj drawable = Drawables.vmColor(vm, 0xffeeeeee);
    vm.call(drawable, "setBounds", "(IIII)V", 1, 2, 5, 8);
    Object copy = vm.call(drawable, "copyBounds", "()Landroid/graphics/Rect;");
    vm.call(drawable, "setBounds", "(IIII)V", 0, 0, 10, 3);
    check(vm.call(copy, "height", "()I").equals(6), "copyBounds returned a live reference");
    vm.call(drawable, "copyBounds", "(Landroid/graphics/Rect;)V", copy);
    check(vm.call(copy, "width", "()I").equals(10), "copyBounds failed to fill destination");
    Vm.Obj shader = vm.allocate("Landroid/graphics/LinearGradient;");
    int[] colors = {0xffff0000, 0xffff0000, 0xff0000ff, 0xff0000ff};
    float[] stops = {0, .5f, .5f, 1};
    Object clamp = vm.framework.graphics.constant("Landroid/graphics/Shader$TileMode;", "CLAMP");
    vm.call(shader, "<init>", "(FFFF[I[FLandroid/graphics/Shader$TileMode;)V",
        0, 0, Float.floatToIntBits(10), 0, colors, stops, clamp);
    java.util.Arrays.fill(colors, 0);
    Vm.Obj paint = vm.construct("Landroid/graphics/Paint;");
    vm.call(paint, "setShader", "(Landroid/graphics/Shader;)Landroid/graphics/Shader;", shader);
    BufferedImage image = GuestCanvas.buffer(10, 3);
    try (var canvas = new GuestCanvas(image.createGraphics(), 10, 3, null)) {
      vm.call(canvas.peer, "drawRect", "(Landroid/graphics/Rect;Landroid/graphics/Paint;)V", copy, paint);
    }
    pixel(image, 1, 1, 0xffff0000);
    pixel(image, 8, 1, 0xff0000ff);
    image.flush();
  }

  /** The scratch frame can be reused as soon as the crop has been taken. */
  private static void webpShots() throws Exception {
    BufferedImage frame = new BufferedImage(7, 6, BufferedImage.TYPE_INT_ARGB_PRE);
    int[] colors = {0xffc02010, 0x80ff0000, 0xff20c010, 0xff1020c0};
    for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
      frame.setRGB(2 + i, 1 + j, colors[j / 2 * 2 + i / 2]);
    }
    var original = new WebpShot(new WebpRegion(2, 1, 4, 4, 0, 100));
    var region = WebpRegion.parse("shot-webp 2 1 4 4 2 30".split(" "));
    var small = new WebpShot(region);
    check(original.crop(frame).equals("ok") && small.crop(frame).equals("ok"), "WebP crop");
    var outside = new WebpShot(new WebpRegion(Integer.MAX_VALUE, 1, 4, 4, 1, 30));
    check(!outside.crop(frame).equals("ok"), "overflowing crop accepted");
    int[] expected = frame.getRGB(2, 1, 4, 4, null, 0, 4);
    Arrays.fill(Bitmaps.pixels(frame), 0);
    check(Arrays.equals(WebP.read(original.encode()).frames().get(0).argb(), expected), "WebP shared frame or premultiplied colors");
    byte[] body = small.encode();
    var decoded = WebP.read(body);
    check(decoded.width() == 2 && decoded.height() == 2, "WebP scaled dimensions");
    check(Arrays.equals(decoded.frames().get(0).argb(), colors), "WebP scaled crop or quality loss");
    String reply = region.answer(body);
    String prefix = "ok webp 2 2 ";
    check(reply.startsWith(prefix) && Arrays.equals(body, Base64.getDecoder().decode(reply.substring(prefix.length()))),
        "WebP one-line reply");
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(java.util.List.of(), "fixture");
    Object matrix = vm.construct("Landroid/graphics/Matrix;");
    vm.call(matrix, "setTranslate", "(FF)V", Float.floatToIntBits(3), Float.floatToIntBits(4));
    float[] values = new float[9];
    vm.call(matrix, "getValues", "([F)V", values);
    check(java.util.Arrays.equals(values, new float[]{1,0,3, 0,1,4, 0,0,1}), "matrix row order");
    Shader program = new Shader("""
        half4 main(float2 p) {
          float d = length(float2(3,4));
          return half4(smoothstep(0,10,d), pow(0.5,2), step(1,p.x) * exp(0), 1);
        }
        """);
    BufferedImage pixels = new BufferedImage(2, 1, BufferedImage.TYPE_INT_RGB);
    var g = pixels.createGraphics();
    try {
      program.paint(g, 0, 0, 2, 1);
      pixel(pixels, 0, 0, 0xff804000);
      pixel(pixels, 1, 0, 0xff8040ff);
    } finally {
      g.dispose();
      pixels.flush();
    }
    egl();
    largeTriangles();
    eglWindow();
    eglAlpha();
    gradients();
    relativeBounds();
    surfaces();
    shadows();
    pictures();
    webpShots();
    System.out.println("ART graphics checks passed (" + Gles.status() + ")");
  }
}
