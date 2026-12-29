package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import static dev.apksim.art.SoftwareTriangles.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

/**
 * Native libEGL and libGLESv2/v3 bridged to SoftwareEgl, plus Vulkan's incompatible-driver stub.
 * ARM64 native code can initialize EGL, create ES 2/3 contexts and window/pbuffer surfaces,
 * draw with shaders/VBOs/textures/depth/blending/culling, read pixels, and swap to ANativeWindow.
 */
final class ArmGl {
  static final int SUCCESS = 0x3000, NOT_INITIALIZED = 0x3001, BAD_CONTEXT = 0x3006, BAD_DISPLAY = 0x3008, BAD_PARAMETER = 0x300c;
  private static final String BASE = "Landroid/opengl/EGL", DISP = BASE + "Display;", CTX = BASE + "Context;",
      SURF = BASE + "Surface;", CFG = BASE + "Config;";
  private final ArmRuntime rt;
  private final ArmLibc libc;
  private final ArmMemory mem;
  private final ThreadLocal<boolean[]> told = ThreadLocal.withInitial(() -> new boolean[1]);

  ArmGl(ArmRuntime rt, ArmLibc libc) { this.rt = rt; this.libc = libc; mem = rt.mem; }

  private SoftwareEgl egl() { return rt.vm.framework.graphics.egl; }

  private long toNative(Object value) { return egl().nativeHandle(value); }

  private Obj fromNative(long handle, String noneType) {
    return handle == 0 ? rt.vm.framework.context.instance(noneType) : egl().fromNative(handle);
  }

  private int[] readAttribs(long ptr) { return readAttribs(ptr, 4); }
  private int[] readAttribs(long ptr, int stride) {
    if (ptr == 0) return null;
    int[] buf = new int[64];
    int n = 0;
    while (n < buf.length - 1) {
      int k = (int) mem.read(ptr + (long) stride * n, stride);
      buf[n++] = k;
      if (k == 0x3038) break; // EGL_NONE
      if (n < buf.length - 1) buf[n++] = (int) mem.read(ptr + (long) stride * (n - 1), stride);
    }
    if (buf[n - 1] != 0x3038) buf[n - 1] = 0x3038;
    return java.util.Arrays.copyOf(buf, n);
  }

  private static int iarg(ArmMemory mem, ArmCpu cpu, int n) {
    return n < 8 ? (int) cpu.x[n] : (int) mem.read(cpu.x[31] + 8L * (n - 8), 4);
  }

  private static long larg(ArmMemory mem, ArmCpu cpu, int n) {
    return n < 8 ? cpu.x[n] : mem.read(cpu.x[31] + 8L * (n - 8), 8);
  }

  private static int farg(ArmCpu cpu, int n) { return (int) cpu.v[n]; }

  private int[] readInts(long ptr, int count) {
    int[] out = new int[count];
    for (int i = 0; i < count; i++) out[i] = (int) mem.read(ptr + 4L * i, 4);
    return out;
  }

  private void writeInts(long ptr, int[] values) {
    if (ptr == 0) return;
    for (int i = 0; i < values.length; i++) mem.write(ptr + 4L * i, 4, values[i]);
  }

  private float[] readFloats(long ptr, int count) {
    float[] out = new float[count];
    for (int i = 0; i < count; i++) out[i] = Float.intBitsToFloat((int) mem.read(ptr + 4L * i, 4));
    return out;
  }

  ArmImport bind(String name) {
    if (name.startsWith("egl") && name.length() > 3 && Character.isUpperCase(name.charAt(3))) return egl(name);
    if (GL_PROCS.contains(name)) return (cpu, s) -> {
      GuestGraphics graphics = rt.vm.framework.graphics;
      SoftwareEgl display = graphics.egl.current() ? graphics.egl : graphics.legacyEgl.current() ? graphics.legacyEgl : null;
      if (display != null) return gl(display, name, cpu);
      boolean[] once = told.get();
      if (!once[0]) {
        once[0] = true;
        System.err.println("E/libEGL: call to OpenGL ES API with no current context (logged once per thread): " + name);
      }
      cpu.v[0] = cpu.hi[0] = 0;
      return 0;
    };
    return switch (name) {
      case "vkGetInstanceProcAddr" -> (cpu, s) -> {
        String wanted = mem.string(cpu.x[1], 256);
        return switch (wanted) {
          case "vkCreateInstance", "vkEnumerateInstanceVersion", "vkEnumerateInstanceExtensionProperties",
              "vkEnumerateInstanceLayerProperties" -> rt.system(wanted);
          default -> 0;
        };
      };
      case "vkCreateInstance" -> (cpu, s) -> -9 & 0xffffffffL; // VK_ERROR_INCOMPATIBLE_DRIVER
      case "vkEnumerateInstanceVersion" -> (cpu, s) -> { mem.write(cpu.x[0], 4, 1 << 22); return 0; };
      case "vkEnumerateInstanceExtensionProperties" -> (cpu, s) -> { mem.write(cpu.x[1], 4, 0); return 0; };
      case "vkEnumerateInstanceLayerProperties" -> (cpu, s) -> { mem.write(cpu.x[0], 4, 0); return 0; };
      default -> null;
    };
  }

  // Extension probes must not get callable addresses for unknown GL entry points.
  private static final java.util.Set<String> GL_PROCS = java.util.Set.of(
      "glActiveTexture", "glAttachShader", "glBindAttribLocation", "glBindBuffer", "glBindTexture",
      "glBindVertexArray", "glBlendColor", "glBlendEquation", "glBlendEquationSeparate", "glBlendFunc",
      "glBlendFuncSeparate", "glBufferData", "glBufferSubData", "glClear", "glClearColor",
      "glClearDepthf", "glClearStencil", "glColorMask", "glCompileShader", "glCreateProgram",
      "glCreateShader", "glCullFace", "glDeleteBuffers", "glDeleteProgram", "glDeleteShader",
      "glDeleteTextures", "glDeleteVertexArrays", "glDepthFunc", "glDepthMask", "glDepthRangef",
      "glDetachShader", "glDisable", "glDisableVertexAttribArray", "glDrawArrays", "glDrawElements",
      "glEnable", "glEnableVertexAttribArray", "glFinish", "glFlush", "glFrontFace",
      "glGenBuffers", "glGenTextures", "glGenVertexArrays", "glGenerateMipmap", "glGetAttribLocation",
      "glEGLImageTargetTexture2DOES", "glGetActiveUniform", "glGetBooleanv", "glGetError", "glGetFloatv", "glGetIntegerv", "glGetProgramInfoLog", "glGetProgramiv", "glGetShaderInfoLog",
      "glGetShaderiv", "glGetString", "glGetStringi", "glGetUniformLocation", "glHint", "glIsBuffer",
      "glIsEnabled", "glIsProgram", "glIsShader", "glIsTexture", "glIsVertexArray",
      "glLineWidth", "glLinkProgram", "glPixelStorei", "glPolygonOffset", "glReadPixels",
      "glScissor", "glShaderSource", "glStencilFuncSeparate", "glStencilMaskSeparate", "glStencilOpSeparate",
      "glStencilFunc", "glStencilMask", "glStencilOp",
      "glTexImage2D", "glTexParameterf", "glTexParameteri", "glTexSubImage2D", "glUniform1i",
      "glUniform1iv", "glUniform4f", "glUniform4fv", "glUniformMatrix4fv", "glUseProgram",
      "glVertexAttribPointer", "glViewport",
      "glBindFramebuffer", "glBindRenderbuffer", "glBlitFramebuffer", "glCheckFramebufferStatus",
      "glDeleteFramebuffers", "glDeleteRenderbuffers", "glFramebufferRenderbuffer", "glFramebufferTextureLayer",
      "glInvalidateFramebuffer", "glInvalidateSubFramebuffer", "glGetFramebufferAttachmentParameteriv",
      "glFramebufferTexture2D", "glTexStorage2D", "glGenFramebuffers", "glGenRenderbuffers", "glIsFramebuffer", "glIsRenderbuffer",
      "glRenderbufferStorage", "glRenderbufferStorageMultisample", "glTexImage3D", "glTexSubImage3D",
      "glMapBufferRange", "glUnmapBuffer", "glFlushMappedBufferRange",
      "glFenceSync", "glClientWaitSync", "glDeleteSync", "glIsSync");

  private ArmImport egl(String name) {
    return switch (name) {
      case "eglGetDisplay" -> (cpu, s) -> toNative(egl().call(rt.vm, "eglGetDisplay", DISP, new Object[]{(int) cpu.x[0]}));
      case "eglGetPlatformDisplay", "eglGetPlatformDisplayEXT" ->
          (cpu, s) -> toNative(egl().call(rt.vm, "eglGetDisplay", DISP, new Object[]{(int) cpu.x[1]}));
      case "eglGetError" -> (cpu, s) -> (int) egl().call(rt.vm, "eglGetError", "I", new Object[0]);
      case "eglGetProcAddress" -> (cpu, s) -> {
        String wanted = mem.string(cpu.x[0], 256);
        if (wanted.startsWith("egl")) return egl(wanted) == null ? 0 : rt.system(wanted);
        return GL_PROCS.contains(wanted) ? rt.system(wanted) : 0;
      };
      case "eglGetCurrentDisplay" -> (cpu, s) -> toNative(egl().call(rt.vm, "eglGetCurrentDisplay", DISP, new Object[0]));
      case "eglGetCurrentContext" -> (cpu, s) -> toNative(egl().call(rt.vm, "eglGetCurrentContext", CTX, new Object[0]));
      case "eglGetCurrentSurface" ->
          (cpu, s) -> toNative(egl().call(rt.vm, "eglGetCurrentSurface", SURF, new Object[]{(int) cpu.x[0]}));
      case "eglReleaseThread" -> (cpu, s) -> (int) egl().call(rt.vm, "eglReleaseThread", "Z", new Object[0]);
      case "eglBindAPI" -> (cpu, s) -> (int) egl().call(rt.vm, "eglBindAPI", "Z", new Object[]{(int) cpu.x[0]});
      case "eglQueryAPI" -> (cpu, s) -> (int) egl().call(rt.vm, "eglQueryAPI", "I", new Object[0]);
      case "eglWaitGL", "eglWaitNative", "eglWaitClient" -> (cpu, s) -> 1;
      case "eglInitialize" -> (cpu, s) -> {
        Obj dpy = fromNative(cpu.x[0], DISP);
        int[] maj = new int[1], min = new int[1];
        int ok = (int) egl().call(rt.vm, "eglInitialize", "Z", new Object[]{dpy, maj, 0, min, 0});
        if (ok == 1) {
          if (cpu.x[1] != 0) mem.write(cpu.x[1], 4, maj[0]);
          if (cpu.x[2] != 0) mem.write(cpu.x[2], 4, min[0]);
        }
        return ok;
      };
      case "eglTerminate" -> (cpu, s) -> (int) egl().call(rt.vm, "eglTerminate", "Z", new Object[]{fromNative(cpu.x[0], DISP)});
      case "eglQueryString" -> (cpu, s) -> {
        if (cpu.x[0] == 0) {
          if ((int) cpu.x[1] == 0x3054) return libc.literal("1.5");
          if ((int) cpu.x[1] == 0x3055) return libc.literal("EGL_EXT_client_extensions");
          egl().setError(BAD_DISPLAY);
          return 0;
        }
        Object str = egl().call(rt.vm, "eglQueryString", "Ljava/lang/String;", new Object[]{fromNative(cpu.x[0], DISP), (int) cpu.x[1]});
        return str == null ? 0 : libc.literal((String) str);
      };
      case "eglChooseConfig" -> (cpu, s) -> {
        Obj dpy = fromNative(cpu.x[0], DISP);
        int[] attrs = readAttribs(cpu.x[1]);
        long configsPtr = cpu.x[2];
        int configSize = (int) cpu.x[3];
        long numPtr = cpu.x[4];
        if (configSize < 0 || numPtr == 0) { egl().setError(BAD_PARAMETER); return 0; }
        Object[] dest = configsPtr == 0 ? null : new Object[1]; // one software config
        int[] num = new int[1];
        int ok = (int) egl().call(rt.vm, "eglChooseConfig", "Z", new Object[]{dpy, attrs, 0, dest, 0, configSize, num, 0});
        if (ok == 1) {
          if (numPtr != 0) mem.write(numPtr, 4, num[0]);
          if (dest != null) for (int i = 0; i < num[0]; i++) mem.write(configsPtr + 8L * i, 8, toNative(dest[i]));
        }
        return ok;
      };
      case "eglGetConfigs" -> (cpu, s) -> {
        Obj dpy = fromNative(cpu.x[0], DISP);
        long configsPtr = cpu.x[1];
        int configSize = (int) cpu.x[2];
        long numPtr = cpu.x[3];
        if (configSize < 0 || numPtr == 0) { egl().setError(BAD_PARAMETER); return 0; }
        Object[] dest = configsPtr == 0 ? null : new Object[1]; // one software config
        int[] num = new int[1];
        int ok = (int) egl().call(rt.vm, "eglGetConfigs", "Z", new Object[]{dpy, dest, 0, configSize, num, 0});
        if (ok == 1) {
          if (numPtr != 0) mem.write(numPtr, 4, num[0]);
          if (dest != null) for (int i = 0; i < num[0]; i++) mem.write(configsPtr + 8L * i, 8, toNative(dest[i]));
        }
        return ok;
      };
      case "eglGetConfigAttrib" -> (cpu, s) -> {
        int[] val = new int[1];
        int ok = (int) egl().call(rt.vm, "eglGetConfigAttrib", "Z",
            new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], CFG), (int) cpu.x[2], val, 0});
        if (ok == 1 && cpu.x[3] != 0) mem.write(cpu.x[3], 4, val[0]);
        return ok;
      };
      case "eglCreateContext" -> (cpu, s) -> toNative(egl().call(rt.vm, "eglCreateContext", CTX,
          new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], CFG), fromNative(cpu.x[2], CTX), readAttribs(cpu.x[3]), 0}));
      case "eglCreatePbufferSurface" -> (cpu, s) -> toNative(egl().call(rt.vm, "eglCreatePbufferSurface", SURF,
          new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], CFG), readAttribs(cpu.x[2]), 0}));
      case "eglCreateWindowSurface", "eglCreatePlatformWindowSurface", "eglCreatePlatformWindowSurfaceEXT" -> (cpu, s) -> {
        return toNative(egl().call(rt.vm, "eglCreateWindowSurface", SURF,
            new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], CFG), libc.windows, readAttribs(cpu.x[3]), 0, cpu.x[2]}));
      };
      case "eglDestroyContext" -> (cpu, s) -> {
        int ok = (int) egl().call(rt.vm, "eglDestroyContext", "Z",
            new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], CTX)});
        return ok;
      };
      case "eglDestroySurface" -> (cpu, s) -> {
        int ok = (int) egl().call(rt.vm, "eglDestroySurface", "Z",
            new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], SURF)});
        return ok;
      };
      case "eglMakeCurrent" -> (cpu, s) -> (int) egl().call(rt.vm, "eglMakeCurrent", "Z",
          new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], SURF), fromNative(cpu.x[2], SURF), fromNative(cpu.x[3], CTX)});
      case "eglQueryContext" -> (cpu, s) -> {
        int[] val = new int[1];
        int ok = (int) egl().call(rt.vm, "eglQueryContext", "Z",
            new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], CTX), (int) cpu.x[2], val, 0});
        if (ok == 1 && cpu.x[3] != 0) mem.write(cpu.x[3], 4, val[0]);
        return ok;
      };
      case "eglQuerySurface" -> (cpu, s) -> {
        int[] val = new int[1];
        int ok = (int) egl().call(rt.vm, "eglQuerySurface", "Z",
            new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], SURF), (int) cpu.x[2], val, 0});
        if (ok == 1 && cpu.x[3] != 0) mem.write(cpu.x[3], 4, val[0]);
        return ok;
      };
      case "eglSurfaceAttrib" -> (cpu, s) -> (int) egl().call(rt.vm, "eglSurfaceAttrib", "Z",
          new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], SURF), (int) cpu.x[2], (int) cpu.x[3]});
      case "eglPresentationTimeANDROID" -> (cpu, s) -> (int) egl().call(rt.vm, "eglPresentationTimeANDROID", "Z",
          new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], SURF), cpu.x[2]});
      case "eglSwapInterval" -> (cpu, s) -> (int) egl().call(rt.vm, "eglSwapInterval", "Z",
          new Object[]{fromNative(cpu.x[0], DISP), (int) cpu.x[1]});
      case "eglSwapBuffers", "eglSwapBuffersWithDamageKHR", "eglSwapBuffersWithDamageEXT" -> (cpu, s) -> (int) egl().call(rt.vm, "eglSwapBuffers", "Z",
          new Object[]{fromNative(cpu.x[0], DISP), fromNative(cpu.x[1], SURF)});
      case "eglGetNativeClientBufferANDROID" -> (cpu, s) -> {
        long buffer = cpu.x[0];
        if (!libc.bitmaps.retain(buffer)) { egl().setError(BAD_PARAMETER); return 0; }
        libc.bitmaps.release(buffer); // The returned client buffer borrows the caller's reference.
        egl().setError(SUCCESS);
        return buffer;
      };
      case "eglCreateImage", "eglCreateImageKHR" -> (cpu, s) -> egl().createImage(fromNative(cpu.x[0], DISP),
          cpu.x[1], (int) cpu.x[2], libc.bitmaps, cpu.x[3], readAttribs(cpu.x[4], name.endsWith("KHR") ? 4 : 8));
      case "eglDestroyImage", "eglDestroyImageKHR" -> (cpu, s) -> egl().destroyImage(fromNative(cpu.x[0], DISP), cpu.x[1]);
      case "eglCopyBuffers", "eglCreatePbufferFromClientBuffer", "eglCreatePixmapSurface",
          "eglCreateSync", "eglCreateSyncKHR", "eglDestroySync", "eglDestroySyncKHR",
          "eglClientWaitSync", "eglClientWaitSyncKHR", "eglWaitSync", "eglWaitSyncKHR",
          "eglBindTexImage", "eglReleaseTexImage", "eglSetDamageRegionKHR", "eglDupNativeFenceFDANDROID" ->
          (cpu, s) -> { egl().setError(BAD_PARAMETER); return 0; };
      default -> null;
    };
  }

  private long gl(SoftwareEgl display, String name, ArmCpu cpu) {
    switch (name) {
      case "glEGLImageTargetTexture2DOES" -> {
        egl().targetImage(display.currentContext(), (int) cpu.x[0], cpu.x[1]);
        return 0;
      }
      case "glGetError" -> { return (int) display.gl(name, new Object[0]); }
      case "glGetString", "glGetStringi" -> {
        Object value = display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1]});
        return value == null ? 0 : libc.literal((String) value);
      }
      case "glGetFloatv" -> {
        int pname = (int) cpu.x[0];
        float[] out = SoftwareEgl.floatState(display.currentContext(), pname);
        if (out == null)
          throw new UnsupportedOperationException("ARM64 GL call: glGetFloatv 0x" + Integer.toHexString(pname));
        for (int i = 0; i < out.length; i++) mem.write(cpu.x[1] + 4L * i, 4, Float.floatToRawIntBits(out[i]));
        return 0;
      }
      case "glGetBooleanv" -> {
        int pname = (int) cpu.x[0];
        boolean[] out = SoftwareEgl.booleanState(display.currentContext(), pname);
        if (out == null)
          throw new UnsupportedOperationException("ARM64 GL call: glGetBooleanv 0x" + Integer.toHexString(pname));
        for (int i = 0; i < out.length; i++) mem.write(cpu.x[1] + i, 1, out[i] ? 1 : 0);
        return 0;
      }
      case "glGetIntegerv" -> {
        int pname = (int) cpu.x[0];
        int count = pname == 0xba2 || pname == 0xc10 ? 4 : pname == 0xd3a ? 2 : 1;
        int[] out = new int[count];
        Object res = display.gl(name, new Object[]{pname, out, 0});
        if (res == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: glGetIntegerv 0x" + Integer.toHexString(pname));
        writeInts(cpu.x[1], out);
        return 0;
      }
      case "glCheckFramebufferStatus", "glIsFramebuffer", "glIsRenderbuffer",
          "glIsEnabled", "glIsShader", "glIsProgram", "glIsBuffer", "glIsTexture", "glIsVertexArray" -> {
        return (int) display.gl(name, new Object[]{(int) cpu.x[0]});
      }
      // AAPCS64 leaves the bits above each GLboolean unspecified.
      case "glDepthMask" -> {
        display.gl(name, new Object[]{(int) cpu.x[0] & 255});
        return 0;
      }
      case "glColorMask" -> {
        display.gl(name, new Object[]{(int) cpu.x[0] & 255, (int) cpu.x[1] & 255, (int) cpu.x[2] & 255, (int) cpu.x[3] & 255});
        return 0;
      }
      case "glEnable", "glDisable", "glClear", "glDepthFunc", "glCullFace", "glFrontFace",
          "glBlendEquation", "glClearStencil", "glStencilMask", "glActiveTexture", "glGenerateMipmap",
          "glDeleteShader", "glCompileShader", "glUseProgram", "glDeleteProgram",
          "glEnableVertexAttribArray", "glDisableVertexAttribArray", "glBindVertexArray" -> {
        display.gl(name, new Object[]{(int) cpu.x[0]});
        return 0;
      }
      case "glClearColor", "glBlendColor" -> {
        display.gl(name, new Object[]{farg(cpu, 0), farg(cpu, 1), farg(cpu, 2), farg(cpu, 3)});
        return 0;
      }
      case "glClearDepthf", "glLineWidth" -> {
        display.gl(name, new Object[]{farg(cpu, 0)});
        return 0;
      }
      case "glDepthRangef", "glPolygonOffset" -> {
        display.gl(name, new Object[]{farg(cpu, 0), farg(cpu, 1)});
        return 0;
      }
      case "glStencilFuncSeparate", "glStencilOpSeparate", "glViewport", "glScissor", "glBlendFuncSeparate" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], (int) cpu.x[2], (int) cpu.x[3]});
        return 0;
      }
      case "glStencilMaskSeparate", "glBindFramebuffer", "glBindRenderbuffer", "glBlendFunc", "glBlendEquationSeparate", "glPixelStorei", "glHint",
          "glAttachShader", "glDetachShader", "glBindBuffer", "glBindTexture", "glUniform1i" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1]});
        return 0;
      }
      case "glStencilFunc", "glStencilOp", "glTexParameteri" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], (int) cpu.x[2]});
        return 0;
      }
      case "glTexParameterf" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], farg(cpu, 0)});
        return 0;
      }
      case "glFlush", "glFinish" -> { return 0; }
      case "glCreateShader" -> { return (int) display.gl(name, new Object[]{(int) cpu.x[0]}); }
      case "glCreateProgram" -> { return (int) display.gl(name, new Object[0]); }
      case "glShaderSource" -> {
        int shader = (int) cpu.x[0], count = (int) cpu.x[1];
        long stringsPtr = cpu.x[2], lengthsPtr = cpu.x[3];
        if (count < 0 || count > 4096) { display.currentContext().error(0x501); return 0; }
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < count; i++) {
          long sPtr = mem.read(stringsPtr + 8L * i, 8);
          int len = lengthsPtr == 0 ? -1 : (int) mem.read(lengthsPtr + 4L * i, 4);
          int left = (1 << 20) - sb.length();
          if (len > left || left <= 0) { display.currentContext().error(0x501); return 0; }
          if (len < 0) sb.append(mem.string(sPtr, left));
          else sb.append(new String(mem.get(sPtr, len), StandardCharsets.UTF_8));
        }
        display.gl(name, new Object[]{shader, sb.toString()});
        return 0;
      }
      case "glGetActiveUniform" -> {
        int capacity = (int) cpu.x[2];
        if (capacity < 0) { display.currentContext().error(0x501); return 0; }
        int[] out = new int[2];
        String uniform = (String) display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], out, 0, out, 1});
        if (uniform == null) return 0;
        int written = Math.min(uniform.length(), Math.max(0, capacity - 1));
        if (cpu.x[3] != 0) mem.write(cpu.x[3], 4, written);
        if (cpu.x[4] != 0) mem.write(cpu.x[4], 4, out[0]);
        if (cpu.x[5] != 0) mem.write(cpu.x[5], 4, out[1]);
        if (capacity > 0 && cpu.x[6] != 0) {
          mem.put(cpu.x[6], uniform.substring(0, written).getBytes(StandardCharsets.US_ASCII));
          mem.write(cpu.x[6] + written, 1, 0);
        }
        return 0;
      }
      case "glGetShaderiv", "glGetProgramiv" -> {
        int[] out = new int[1];
        display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], out, 0});
        if (cpu.x[2] != 0) mem.write(cpu.x[2], 4, out[0]);
        return 0;
      }
      case "glGetShaderInfoLog", "glGetProgramInfoLog" -> {
        String log = (String) display.gl(name, new Object[]{(int) cpu.x[0]});
        if (log == null) log = "";
        int maxLen = (int) cpu.x[1];
        long lengthPtr = cpu.x[2], logPtr = cpu.x[3];
        byte[] bytes = log.getBytes(StandardCharsets.UTF_8);
        int written = maxLen <= 0 ? 0 : Math.min(bytes.length, maxLen - 1);
        if (lengthPtr != 0) mem.write(lengthPtr, 4, written);
        if (logPtr != 0 && maxLen > 0) {
          if (written > 0) mem.put(logPtr, java.util.Arrays.copyOf(bytes, written));
          mem.write(logPtr + written, 1, 0);
        }
        return 0;
      }
      case "glLinkProgram" -> {
        display.gl(name, new Object[]{(int) cpu.x[0]});
        return 0;
      }
      case "glBindAttribLocation" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], mem.string(cpu.x[2], 256)});
        return 0;
      }
      case "glGetAttribLocation", "glGetUniformLocation" -> {
        return (int) display.gl(name, new Object[]{(int) cpu.x[0], mem.string(cpu.x[1], 256)});
      }
      case "glUniform1iv" -> {
        int loc = (int) cpu.x[0], count = (int) cpu.x[1];
        display.gl(name, new Object[]{loc, count, count > 0 && count <= 16 && loc != -1 ? readInts(cpu.x[2], count) : new int[0], 0});
        return 0;
      }
      case "glUniform4f" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], farg(cpu, 0), farg(cpu, 1), farg(cpu, 2), farg(cpu, 3)});
        return 0;
      }
      case "glUniform4fv" -> {
        int loc = (int) cpu.x[0], count = (int) cpu.x[1];
        display.gl(name, new Object[]{loc, count, count == 1 ? readFloats(cpu.x[2], 4) : new float[0], 0});
        return 0;
      }
      case "glUniformMatrix4fv" -> {
        int loc = (int) cpu.x[0], count = (int) cpu.x[1], transpose = (int) cpu.x[2] & 255;
        display.gl(name, new Object[]{loc, count, transpose, count == 1 ? readFloats(cpu.x[3], 16) : new float[0], 0});
        return 0;
      }
      case "glGetFramebufferAttachmentParameteriv" -> {
        int[] out = new int[1];
        if (display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], (int) cpu.x[2], out, 0}) == Platform.MISSING)
          throw new UnsupportedOperationException("ARM64 GL call: " + name);
        mem.write(cpu.x[3], 4, out[0]);
        return 0;
      }
      case "glInvalidateFramebuffer", "glInvalidateSubFramebuffer" -> {
        int n = (int) cpu.x[1];
        if (n < 0 || n > MAX_IDS) { display.currentContext().error(0x501); return 0; }
        int[] ids = n == 0 ? new int[0] : readInts(cpu.x[2], n);
        display.gl(name, name.equals("glInvalidateSubFramebuffer")
            ? new Object[]{(int) cpu.x[0], n, ids, 0, (int) cpu.x[3], (int) cpu.x[4], (int) cpu.x[5], (int) cpu.x[6]}
            : new Object[]{(int) cpu.x[0], n, ids, 0});
        return 0;
      }
      case "glGenBuffers", "glGenTextures", "glGenVertexArrays", "glGenFramebuffers", "glGenRenderbuffers" -> {
        int n = (int) cpu.x[0];
        if (n < 0 || n > MAX_IDS) { display.currentContext().error(0x501); return 0; }
        int[] out = new int[Math.max(0, n)];
        display.gl(name, new Object[]{n, out, 0});
        if (n > 0) writeInts(cpu.x[1], out);
        return 0;
      }
      case "glDeleteBuffers", "glDeleteTextures", "glDeleteVertexArrays", "glDeleteFramebuffers", "glDeleteRenderbuffers" -> {
        int n = (int) cpu.x[0];
        if (n < 0 || n > MAX_IDS) { display.currentContext().error(0x501); return 0; }
        int[] ids = n > 0 ? readInts(cpu.x[1], n) : new int[0];
        display.gl(name, new Object[]{n, ids, 0});
        return 0;
      }
      case "glMapBufferRange" -> {
        Object mapped = display.gl(name, new Object[]{(int) cpu.x[0], cpu.x[1], cpu.x[2], (int) cpu.x[3], mem});
        return mapped == null ? 0 : (long) mapped;
      }
      case "glUnmapBuffer" -> { return (int) display.gl(name, new Object[]{(int) cpu.x[0]}); }
      case "glFlushMappedBufferRange" -> {
        display.gl(name, new Object[]{(int) cpu.x[0], cpu.x[1], cpu.x[2]});
        return 0;
      }
      case "glFenceSync" -> { return (long) display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1]}); }
      case "glClientWaitSync" -> { return (int) display.gl(name, new Object[]{cpu.x[0], (int) cpu.x[1], cpu.x[2]}); }
      case "glDeleteSync" -> { display.gl(name, new Object[]{cpu.x[0]}); return 0; }
      case "glIsSync" -> { return (int) display.gl(name, new Object[]{cpu.x[0]}); }
      case "glBufferData" -> {
        int target = (int) cpu.x[0], size = (int) cpu.x[1], usage = (int) cpu.x[3];
        if (cpu.x[1] < 0 || cpu.x[1] > MAX_BUFFER) { display.currentContext().error(cpu.x[1] < 0 ? 0x501 : 0x505); return 0; }
        byte[] data = cpu.x[2] != 0 && size > 0 ? mem.get(cpu.x[2], size) : null;
        display.gl(name, new Object[]{target, size, data, usage});
        return 0;
      }
      case "glBufferSubData" -> {
        int target = (int) cpu.x[0], off = (int) cpu.x[1], size = (int) cpu.x[2];
        if (cpu.x[1] < 0 || cpu.x[1] > MAX_BUFFER || cpu.x[2] < 0 || cpu.x[2] > MAX_BUFFER) {
          display.currentContext().error(0x501);
          return 0;
        }
        byte[] data = cpu.x[3] != 0 && size > 0 ? mem.get(cpu.x[3], size) : null;
        display.gl(name, new Object[]{target, off, size, data});
        return 0;
      }
      case "glFramebufferTexture2D", "glTexStorage2D", "glFramebufferTextureLayer", "glFramebufferRenderbuffer", "glRenderbufferStorage",
          "glRenderbufferStorageMultisample", "glBlitFramebuffer" -> {
        int count = switch (name) {
          case "glBlitFramebuffer" -> 10;
          case "glFramebufferTexture2D", "glTexStorage2D", "glFramebufferTextureLayer", "glRenderbufferStorageMultisample" -> 5;
          default -> 4;
        };
        Object[] args = new Object[count];
        for (int i = 0; i < count; i++) args[i] = iarg(mem, cpu, i);
        if (display.gl(name, args) == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: " + name);
        return 0;
      }
      case "glTexImage3D", "glTexSubImage3D" -> {
        boolean sub = name.equals("glTexSubImage3D");
        int at = sub ? 5 : 3, last = sub ? 10 : 9;
        Object[] args = new Object[last + 1];
        for (int i = 0; i < last; i++) args[i] = iarg(mem, cpu, i);
        int w = (int) args[at], h = (int) args[at + 1], layers = (int) args[at + 2];
        if (w < 0 || h < 0 || layers < 0 || w > 4096 || h > 4096 || layers > 256 || (long) w * h * layers > (1 << 24)) {
          display.currentContext().error(0x501);
          return 0;
        }
        long ptr = larg(mem, cpu, last);
        if (ptr != 0 && w > 0 && h > 0 && layers > 0) {
          // Only RGBA/UNSIGNED_BYTE is supported by the framebuffer layer store.
          if ((int) args[last - 2] != 0x1908 || (int) args[last - 1] != 0x1401)
            throw new UnsupportedOperationException("ARM64 GL call: " + name + " pixel format");
          int align = display.currentContext().unpackAlignment;
          int stride = (w * 4 + align - 1) / align * align;
          long size = ((long) h * layers - 1) * stride + w * 4;
          if (size > MAX_BUFFER) { display.currentContext().error(0x505); return 0; }
          args[last] = mem.get(ptr, (int) size);
        }
        if (display.gl(name, args) == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: " + name);
        return 0;
      }
      case "glTexImage2D" -> {
        int target = iarg(mem, cpu, 0), level = iarg(mem, cpu, 1), internal = iarg(mem, cpu, 2),
            w = iarg(mem, cpu, 3), h = iarg(mem, cpu, 4), border = iarg(mem, cpu, 5),
            format = iarg(mem, cpu, 6), type = iarg(mem, cpu, 7);
        if (w < 0 || h < 0 || w > 4096 || h > 4096) { display.currentContext().error(0x501); return 0; }
        long pixelsPtr = larg(mem, cpu, 8);
        byte[] pixels = null;
        if (pixelsPtr != 0 && w > 0 && h > 0) {
          int bpp = switch (format) { case 0x1908 -> 4; case 0x1907 -> 3; case 0x190a -> 2; default -> 1; };
          int align = display.currentContext().unpackAlignment;
          int rowBytes = ((w * bpp + align - 1) / align) * align;
          pixels = mem.get(pixelsPtr, (h - 1) * rowBytes + w * bpp);
        }
        Object res = display.gl(name, new Object[]{target, level, internal, w, h, border, format, type, pixels});
        if (res == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: glTexImage2D format=0x" + Integer.toHexString(format));
        return 0;
      }
      case "glTexSubImage2D" -> {
        int target = iarg(mem, cpu, 0), level = iarg(mem, cpu, 1), xoff = iarg(mem, cpu, 2), yoff = iarg(mem, cpu, 3),
            w = iarg(mem, cpu, 4), h = iarg(mem, cpu, 5), format = iarg(mem, cpu, 6), type = iarg(mem, cpu, 7);
        if (w < 0 || h < 0 || w > 4096 || h > 4096) { display.currentContext().error(0x501); return 0; }
        long pixelsPtr = larg(mem, cpu, 8);
        byte[] pixels = null;
        if (pixelsPtr != 0 && w > 0 && h > 0) {
          int bpp = switch (format) { case 0x1908 -> 4; case 0x1907 -> 3; case 0x190a -> 2; default -> 1; };
          int align = display.currentContext().unpackAlignment;
          int rowBytes = ((w * bpp + align - 1) / align) * align;
          pixels = mem.get(pixelsPtr, (h - 1) * rowBytes + w * bpp);
        }
        Object res = display.gl(name, new Object[]{target, level, xoff, yoff, w, h, format, type, pixels});
        if (res == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: glTexSubImage2D");
        return 0;
      }
      case "glVertexAttribPointer" -> {
        int index = (int) cpu.x[0], size = (int) cpu.x[1], type = (int) cpu.x[2],
            normalized = (int) cpu.x[3] & 255, stride = (int) cpu.x[4];
        long ptr = cpu.x[5];
        boolean hasVbo = display.currentContext().triangles.arrayBuffer() != 0;
        Object src = hasVbo ? (Object) (int) ptr : new SoftwareTriangles.NativeClient(mem, ptr);
        Object res = display.gl(name, new Object[]{index, size, type, normalized, stride, src});
        if (res == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: glVertexAttribPointer");
        return 0;
      }
      case "glDrawArrays" -> {
        Object res = display.gl(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1], (int) cpu.x[2]});
        if (res == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: glDrawArrays");
        return 0;
      }
      case "glDrawElements" -> {
        int mode = (int) cpu.x[0], count = (int) cpu.x[1], type = (int) cpu.x[2];
        long ptr = cpu.x[3];
        if (count < 0 || count > MAX_VERTICES) { display.currentContext().error(0x501); return 0; }
        boolean hasEbo = display.currentContext().triangles.elementArrayBuffer() != 0;
        Object src;
        if (hasEbo) src = (int) ptr;
        else {
          int elemBytes = type == 0x1401 ? 1 : type == 0x1403 ? 2 : 4;
          src = ptr != 0 && count > 0 ? mem.get(ptr, count * elemBytes) : new byte[0];
        }
        Object res = display.gl(name, new Object[]{mode, count, type, src});
        if (res == Platform.MISSING) throw new UnsupportedOperationException("ARM64 GL call: glDrawElements");
        return 0;
      }
      case "glReadPixels" -> {
        int x = (int) cpu.x[0], y = (int) cpu.x[1], w = (int) cpu.x[2], h = (int) cpu.x[3],
            format = (int) cpu.x[4], type = (int) cpu.x[5];
        if (w < 0 || h < 0 || w > 4096 || h > 4096) { display.currentContext().error(0x501); return 0; }
        if (format != 0x1908 || type != 0x1401) throw new UnsupportedOperationException("ARM64 GL call: glReadPixels");
        long destPtr = cpu.x[6];
        int align = display.currentContext().packAlignment;
        int rowBytes = ((w * 4 + align - 1) / align) * align;
        int total = w > 0 && h > 0 ? (h - 1) * rowBytes + w * 4 : 0;
        ByteBuffer buf = ByteBuffer.allocate(total).order(ByteOrder.BIG_ENDIAN);
        if (!display.readRgba(x, y, w, h, buf)) return 0;
        if (total > 0 && destPtr != 0) {
          if (rowBytes == w * 4) mem.put(destPtr, buf.array());
          else for (int row = 0; row < h; row++)
            mem.put(destPtr + row * rowBytes, buf.array(), row * rowBytes, w * 4);
        }
        return 0;
      }
      default -> throw new UnsupportedOperationException("ARM64 GL call in a software context: " + name);
    }
  }
}
