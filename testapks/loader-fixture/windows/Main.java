package dev.apksim.backfixture;

import android.app.Activity;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.widget.TextView;
import dev.apksim.composeapp.DepJavaFixture;
import java.nio.ByteBuffer;

/** Reuse back-fixture's binary manifest. The APK only reaches a first frame if the guest JNI and GLES checks pass. */
public final class Main extends Activity {
  private static native double bridge(float a, double b, int c, long d, float e, int f, int g, int h,
      double i, double j, double k, double l, double m, double n);

  private static native int sharedFile(String path);

  private static native int readDetached(int fd);

  private static void checkDetach(java.io.File cache) {
    java.io.File source = new java.io.File(cache, "detached.bin");
    try {
      try (java.io.FileOutputStream out = new java.io.FileOutputStream(source)) {
        out.write(new byte[] {42, 13, 10, 26, 0, -1});
      }
      int raw;
      try (ParcelFileDescriptor pfd = ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY);
           java.io.FileInputStream in = new java.io.FileInputStream(pfd.getFileDescriptor())) {
        if (in.read() != 42) throw new AssertionError("first byte");
        raw = pfd.detachFd();
        if (raw < 0 || in.getFD().valid()) throw new AssertionError("detach ownership");
      }
      if (readDetached(raw) != 0) throw new AssertionError("detached binary read or close");
    } catch (java.io.IOException e) {
      throw new AssertionError(e);
    }
  }

  private static double callback(float a, double b, long d, int h) {
    return d == 0x100000004L ? a + b + h : -10;
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    DepJavaFixture.check();
    TextView label = new TextView(this);
    label.setText("Android x86_64 JNI passed\n" + checkEgl());
    setContentView(label);
  }

  private String checkEgl() {
    EGLDisplay d = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    if (!EGL14.eglInitialize(d, new int[1], 0, new int[1], 0)) throw new AssertionError("eglInitialize");
    EGLConfig[] configs = new EGLConfig[1];
    int[] attributes = {EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_RENDERABLE_TYPE,
        EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_RED_SIZE, 8, EGL14.EGL_NONE};
    if (!EGL14.eglChooseConfig(d, attributes, 0, configs, 0, 1, new int[1], 0)) throw new AssertionError("eglChooseConfig");
    int[] size = {EGL14.EGL_WIDTH, 8, EGL14.EGL_HEIGHT, 8, EGL14.EGL_NONE};
    EGLSurface s = EGL14.eglCreatePbufferSurface(d, configs[0], size, 0);
    EGLContext c = EGL14.eglCreateContext(d, configs[0], EGL14.EGL_NO_CONTEXT,
        new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
    try {
      if (!EGL14.eglMakeCurrent(d, s, s, c)) throw new AssertionError("eglMakeCurrent");
      GLES20.glClearColor(1f, 0f, 0f, 1f);
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
      ByteBuffer pixel = ByteBuffer.allocateDirect(4);
      GLES20.glReadPixels(0, 0, 1, 1, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixel);
      if (pixel.getInt(0) != 0xff0000ff) throw new AssertionError("glReadPixels");
      System.loadLibrary("winprobe");
      java.io.File cache = getCacheDir();
      if (!cache.isDirectory() && !cache.mkdirs()) throw new AssertionError("cache directory");
      checkDetach(cache);
      int file = sharedFile(new java.io.File(cache, "shared.bin").getAbsolutePath());
      if (file != 0) throw new AssertionError("shared storage " + file);
      double result = bridge(.25f, .5, 3, 0x100000004L, .75f, 6, 7, 8, 9, 10, 11, 12, 13, 14);
      if (result != 8.75) throw new AssertionError("SysV bridge " + result);
      return "GLES readback passed\n" + GLES20.glGetString(GLES20.GL_RENDERER);
    } finally {
      EGL14.eglMakeCurrent(d, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
      EGL14.eglDestroySurface(d, s);
      EGL14.eglDestroyContext(d, c);
      EGL14.eglTerminate(d);
    }
  }
}
